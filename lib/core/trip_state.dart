import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/mock_places.dart';
import '../data/place_repository.dart';
import '../data/mock_routes.dart' hide DemoRoute, TransportLeg;
import '../data/local_gtfs_planner.dart';
import '../data/transit_fare_rules.dart';
import '../services/osrm_routing_service.dart';
import '../services/transit_api_client.dart';

typedef DemoRoute = RouteOption;
typedef TransportLeg = Segment;

class TripHistoryItem {
  const TripHistoryItem({
    required this.route,
    required this.startedAt,
    required this.completed,
  });

  final DemoRoute route;
  final DateTime startedAt;
  final bool completed;

  TripHistoryItem copyWith({bool? completed}) => TripHistoryItem(
    route: route,
    startedAt: startedAt,
    completed: completed ?? this.completed,
  );
}

FareQuote? _fareQuoteFromRoute(TransitApiPlan plan, Map<String, double> fares) {
  if (fares.isEmpty) return null;
  return FareQuote(
    regular: fares['Regular'],
    student: fares['Student'],
    senior: fares['Senior'],
    pwd: fares['PWD'],
    source: '${plan.dataSource} • ${plan.feedVintage}',
    effectiveDate: null,
    note: 'Route-level estimate for a single ride.',
  );
}

const _emptyRoute = DemoRoute(
  id: 'empty',
  label: '',
  title: '',
  legs: [],
  estimatedMinutes: 0,
  totalFare: 0,
  transfers: 0,
  walkingDistance: 0,
  isRecommended: false,
);

class QuickRouteState extends ChangeNotifier {
  QuickRouteState({
    RouteGeometryService? routeGeometryService,
    Future<LocalGtfsPlanner> Function()? gtfsLoader,
    TransitPlanner? transitPlanner,
    DateTime Function()? clock,
  }) : _routeGeometryService = routeGeometryService ?? OsrmRoutingService(),
       _gtfsLoader = gtfsLoader ?? LocalGtfsPlanner.loadFromAssets,
       _transitPlanner = transitPlanner ?? TransitPlanner(),
       _clock = clock ?? DateTime.now {
    _updateRoutes();
    _load();
    _transitDataReady = _loadTransitData();
  }

  final RouteGeometryService _routeGeometryService;
  final Future<LocalGtfsPlanner> Function() _gtfsLoader;
  final TransitPlanner _transitPlanner;
  final DateTime Function() _clock;
  int _apiRoutesRequestId = 0;
  bool _isApiRouteLoading = false;
  String? _apiRouteNotice;
  String _routeSource = 'Local GTFS';
  LocalGtfsPlanner? _gtfsPlanner;
  Future<void> _transitDataReady = Future<void>.value();
  bool _isTransitDataLoading = true;
  String? _transitDataError;
  bool _isDisposed = false;
  int _routeGeometryRequestId = 0;
  bool _isRouteGeometryLoading = false;
  String? _routeGeometryNotice;

  static const _passengerKey = 'quickroute.passenger';
  static const _transportKey = 'quickroute.transport';
  static const _transportModesKey = 'quickroute.transportModes';
  static const _walkingKey = 'quickroute.walking';
  static const _languageKey = 'quickroute.language';
  static const _simpleMapKey = 'quickroute.simpleMap';
  static const _textSizeKey = 'quickroute.accessibility.textSize';
  static const _highContrastKey = 'quickroute.accessibility.highContrast';
  static const _reduceMotionKey = 'quickroute.accessibility.reduceMotion';
  static const _largeTouchTargetsKey =
      'quickroute.accessibility.largeTouchTargets';
  static const _colourBlindRoutesKey =
      'quickroute.accessibility.colourBlindRoutes';
  static const _stepFreeRoutesKey = 'quickroute.accessibility.stepFreeRoutes';
  static const _navigationAlertsKey =
      'quickroute.accessibility.navigationAlerts';
  static const _journeyNotificationsKey =
      'quickroute.accessibility.journeyNotifications';
  static const _routeListViewKey = 'quickroute.accessibility.routeListView';
  static const _departureKey = 'quickroute.departure';
  static const _savedPlacesKey = 'quickroute.savedPlaces';
  static const _recentPlacesKey = 'quickroute.recentPlaces';
  static const _savedRoutesKey = 'quickroute.savedRoutes';
  static const _tripHistoryKey = 'quickroute.tripHistory';
  static const _savedRouteLimit = 20;
  static const _tripHistoryLimit = 30;

  String _passengerType = 'Regular';
  Set<String> _preferredTransportModes = {
    'LRT-1',
    'LRT-2',
    'Jeepney',
    'City bus (PUB)',
  };
  double _maximumWalkingDistance = 600;
  String _language = 'English';
  bool _simpleMap = true;
  String _textSize = 'System';
  bool _highContrast = false;
  bool _reduceMotion = false;
  bool _largeTouchTargets = false;
  bool _colourBlindSafeRoutes = false;
  bool _stepFreeRoutes = false;
  String _navigationAlerts = 'Voice';
  bool _journeyNotifications = true;
  bool _routeListView = false;
  String _departureChoice = 'Leave now';
  DateTime? _selectedDepartureTime;
  bool _departureChangedBeforePreferencesLoad = false;
  int? _selectedLegIndex;
  int _navigationStepIndex = 0;
  bool _isNavigating = false;
  bool _showRouteDetails = false;
  final List<TripHistoryItem> _tripHistory = [];
  final List<DemoRoute> _savedRoutes = [];
  final Map<String, DateTime> _savedRouteSavedAt = {};
  final List<Place> _savedPlaces = MockPlaceRepository(places: mockPlaces)
      .getSavedPlaces();
  final List<Place> _recentPlaces = MockPlaceRepository(places: mockPlaces)
      .getRecentPlaces();
  Place? _originPlace;
  Place? _destinationPlace;
  Place? _previewPlace;
  int _homeRecenterVersion = 0;
  String? _preferredApiRouteId;
  DemoRoute _selectedRoute = _emptyRoute;
  List<DemoRoute> _routes = const [];
  List<DemoRoute> _modeRoutes = const [];

  DemoRoute get selectedRoute => _selectedRoute;
  List<DemoRoute> get routes => _routes;
  List<DemoRoute> get modeRoutes => _modeRoutes;
  String get passengerType => _passengerType;
  String get preferredTransport => _preferredTransportModes.isEmpty
      ? 'Any'
      : _preferredTransportModes.join(', ');
  Set<String> get preferredTransportModes =>
      Set.unmodifiable(_preferredTransportModes);
  double get maximumWalkingDistance => _maximumWalkingDistance;
  String get language => _language;
  bool get simpleMap => _simpleMap;
  String get textSize => _textSize;
  bool get highContrast => _highContrast;
  bool get reduceMotion => _reduceMotion;
  bool get largeTouchTargets => _largeTouchTargets;
  bool get colourBlindSafeRoutes => _colourBlindSafeRoutes;
  bool get stepFreeRoutes => _stepFreeRoutes;
  String get navigationAlerts => _navigationAlerts;
  bool get journeyNotifications => _journeyNotifications;
  bool get routeListView => _routeListView;
  String get departureChoice => _departureChoice;
  DateTime? get selectedDepartureTime => _selectedDepartureTime;
  bool get isNavigating => _isNavigating;
  bool get isRouteGeometryLoading => _isRouteGeometryLoading;
  String? get routeGeometryNotice => _routeGeometryNotice;
  bool get isTransitDataLoading => _isTransitDataLoading;
  String? get transitDataError => _transitDataError;
  bool get isApiRouteLoading => _isApiRouteLoading;
  String? get apiRouteNotice => _apiRouteNotice;
  String get routeSource => _routeSource;
  Future<void> get transitDataReady => _transitDataReady;
  bool get showRouteDetails => _showRouteDetails;
  int get navigationStepIndex => _navigationStepIndex;
  List<TripHistoryItem> get tripHistory => List.unmodifiable(_tripHistory);
  List<DemoRoute> get savedRoutes => List.unmodifiable(_savedRoutes);
  DateTime? savedAtForRoute(DemoRoute route) =>
      _savedRouteSavedAt[_routeSignature(route)];
  List<Place> get savedPlaces => List.unmodifiable(_savedPlaces);
  List<Place> get recentPlaces => List.unmodifiable(_recentPlaces);
  List<Place> get railStations => _gtfsPlanner?.railStations ?? const [];
  int? get selectedLegIndex => _selectedLegIndex;
  Place? get originPlace => _originPlace;
  Place? get destinationPlace => _destinationPlace;
  Place? get previewPlace => _previewPlace;
  int get homeRecenterVersion => _homeRecenterVersion;
  bool get hasPlannedTrip => _originPlace != null && _destinationPlace != null;
  bool get hasActiveTrip => hasPlannedTrip && _routes.isNotEmpty;
  bool get hasTransitOptions => _routes.any(
    (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
  );
  String get origin => _originPlace?.name ?? 'Starting point';
  String get destination => _destinationPlace?.name ?? 'Destination';
  List<LatLng> get selectedRouteGeometry =>
      hasActiveTrip ? _selectedRoute.geometry ?? const [] : const [];

  double? get selectedFare => _selectedRoute.fareForPassenger(_passengerType);

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_isDisposed) return;
    _passengerType = _canonicalPassengerType(
      prefs.getString(_passengerKey) ?? 'Regular',
    );
    final storedModes = prefs.getStringList(_transportModesKey);
    if (storedModes != null) {
      final supportedModes = storedModes
          .where(_supportedModes.contains)
          .toSet();
      _preferredTransportModes =
          storedModes.isNotEmpty && supportedModes.isEmpty
          ? Set<String>.from(_supportedModes)
          : supportedModes;
    } else {
      _preferredTransportModes = switch (prefs.getString(_transportKey)) {
        'LRT' => {'LRT-1', 'LRT-2'},
        'Jeep / E-jeep' => {'Jeepney'},
        'Bus' => {'City bus (PUB)'},
        _ => _preferredTransportModes,
      };
    }
    _maximumWalkingDistance = prefs.getDouble(_walkingKey) ?? 600;
    _language = prefs.getString(_languageKey) ?? 'English';
    _simpleMap = prefs.getBool(_simpleMapKey) ?? true;
    _textSize = prefs.getString(_textSizeKey) ?? 'System';
    _highContrast = prefs.getBool(_highContrastKey) ?? false;
    _reduceMotion = prefs.getBool(_reduceMotionKey) ?? false;
    _largeTouchTargets = prefs.getBool(_largeTouchTargetsKey) ?? false;
    _colourBlindSafeRoutes = prefs.getBool(_colourBlindRoutesKey) ?? false;
    _stepFreeRoutes = prefs.getBool(_stepFreeRoutesKey) ?? false;
    _navigationAlerts = prefs.getString(_navigationAlertsKey) ?? 'Voice';
    _journeyNotifications = prefs.getBool(_journeyNotificationsKey) ?? true;
    _routeListView = prefs.getBool(_routeListViewKey) ?? false;
    if (!_departureChangedBeforePreferencesLoad) {
      final storedDeparture = prefs.getString(_departureKey) ?? 'Leave now';
      if (storedDeparture == 'Leave now') {
        _departureChoice = storedDeparture;
        _selectedDepartureTime = null;
      } else {
        final parsedDeparture = DateTime.tryParse(storedDeparture);
        if (parsedDeparture != null) {
          _setDepartureDisplay(parsedDeparture);
        } else {
          final legacyTime = RegExp(
            r'(\d{1,2}):(\d{2})\s*(AM|PM)$',
            caseSensitive: false,
          ).firstMatch(storedDeparture);
          if (legacyTime == null) {
            _departureChoice = 'Leave now';
            _selectedDepartureTime = null;
          } else {
            final now = _clock();
            _setDepartureDisplay(_dateTimeForClock(now, legacyTime));
          }
        }
      }
    }
    final savedIds = prefs.getStringList(_savedPlacesKey);
    final recentIds = prefs.getStringList(_recentPlacesKey);
    if (savedIds != null) {
      _savedPlaces
        ..clear()
        ..addAll(_placesByIds(savedIds));
    }
    if (recentIds != null) {
      _recentPlaces
        ..clear()
        ..addAll(_placesByIds(recentIds));
    }
    final savedRouteJson = prefs.getStringList(_savedRoutesKey);
    if (savedRouteJson != null) {
      final restoredRoutes = _decodePersistedRoutes(savedRouteJson)
          .toList(growable: false);
      _savedRoutes
        ..clear()
        ..addAll(restoredRoutes);
      _savedRouteSavedAt.clear();
      for (final value in savedRouteJson) {
        final route = _decodeRoute(value);
        final savedAt = _decodeSavedRouteSavedAt(value);
        if (route != null && savedAt != null) {
          _savedRouteSavedAt[_routeSignature(route)] = savedAt;
        }
      }
    }
    final tripHistoryJson = prefs.getStringList(_tripHistoryKey);
    if (tripHistoryJson != null) {
      _tripHistory
        ..clear()
        ..addAll(_decodePersistedTripHistory(tripHistoryJson));
    }
    _updateRoutes();
  }

  void selectRoute(DemoRoute route) {
    DemoRoute? matchingRoute;
    for (final candidate in _routes) {
      if (_candidateRouteSignature(candidate) ==
          _candidateRouteSignature(route)) {
        matchingRoute = candidate;
        break;
      }
    }
    if (matchingRoute == null) {
      for (final candidate in _routes) {
        if (candidate.id == route.id) {
          matchingRoute = candidate;
          break;
        }
      }
    }
    final signature = _routeSignature(route);
    if (matchingRoute == null) {
      for (final candidate in _routes) {
        if (_routeSignature(candidate) == signature) {
          matchingRoute = candidate;
          break;
        }
      }
    }
    if (matchingRoute == null) return;
    if (_isNavigating &&
        _routeSignature(matchingRoute) != _routeSignature(_selectedRoute)) {
      _isNavigating = false;
      _navigationStepIndex = 0;
    }
    _selectedRoute = matchingRoute;
    _selectedLegIndex = null;
    _showRouteDetails = true;
    notifyListeners();
    _loadSelectedRouteGeometry();
  }

  void showRouteList() {
    if (!_showRouteDetails) return;
    _showRouteDetails = false;
    _selectedLegIndex = null;
    notifyListeners();
  }

  void selectLeg(int? index) {
    _selectedLegIndex = index;
    notifyListeners();
  }

  bool isRouteSaved(DemoRoute route) => _savedRoutes.any(
    (savedRoute) => _routeSignature(savedRoute) == _routeSignature(route),
  );

  Future<void> toggleSavedRoute(DemoRoute route) async {
    final routeSignature = _routeSignature(route);
    final savedIndex = _savedRoutes.indexWhere(
      (savedRoute) => _routeSignature(savedRoute) == routeSignature,
    );
    if (savedIndex >= 0) {
      _savedRoutes.removeAt(savedIndex);
      _savedRouteSavedAt.remove(routeSignature);
    } else {
      _savedRoutes.add(route);
      _savedRouteSavedAt[routeSignature] = DateTime.now();
      if (_savedRoutes.length > _savedRouteLimit) {
        for (final removedRoute in _savedRoutes.take(
          _savedRoutes.length - _savedRouteLimit,
        )) {
          _savedRouteSavedAt.remove(_routeSignature(removedRoute));
        }
        _savedRoutes.removeRange(0, _savedRoutes.length - _savedRouteLimit);
      }
    }
    notifyListeners();
    await _persistSavedRoutes();
  }

  bool openSavedRoute(DemoRoute route) {
    if (route.originPlace == null ||
        route.destinationPlace == null ||
        route.legs.isEmpty ||
        route.id.isEmpty) {
      return false;
    }
    _originPlace = route.originPlace;
    _destinationPlace = route.destinationPlace;
    _resetDepartureForNewTrip();
    _preferredApiRouteId = null;
    _routes = [route];
    _modeRoutes = _routes;
    _selectedRoute = route;
    _routeSource = 'Saved trip';
    _selectedLegIndex = null;
    _showRouteDetails = true;
    _isNavigating = false;
    _navigationStepIndex = 0;
    notifyListeners();
    if (_selectedRoute.id != _emptyRoute.id) _loadSelectedRouteGeometry();
    return true;
  }

  bool planSavedRoute(DemoRoute route) {
    if (route.originPlace == null ||
        route.destinationPlace == null ||
        route.legs.isEmpty ||
        route.id.isEmpty) {
      return false;
    }
    _originPlace = route.originPlace;
    _destinationPlace = route.destinationPlace;
    _resetDepartureForNewTrip();
    _preferredApiRouteId = null;
    _showRouteDetails = false;
    _updateRoutes();
    return true;
  }

  void swapLocations() {
    final origin = _originPlace;
    _originPlace = _destinationPlace;
    _destinationPlace = origin;
    _resetDepartureForNewTrip();
    _updateRoutes();
  }

  void clearTrip() {
    _resetDepartureForNewTrip();
    _originPlace = null;
    _destinationPlace = null;
    _routes = const [];
    _modeRoutes = const [];
    _selectedRoute = _emptyRoute;
    _selectedLegIndex = null;
    _showRouteDetails = false;
    _isNavigating = false;
    _navigationStepIndex = 0;
    notifyListeners();
  }

  void recenterHomeMap() {
    _homeRecenterVersion++;
    notifyListeners();
  }

  void startNavigation() {
    if (!hasActiveTrip || _isNavigating) return;
    _isNavigating = true;
    _navigationStepIndex = 0;
    _selectedLegIndex = 0;
    _tripHistory.insert(
      0,
      TripHistoryItem(
        route: _selectedRoute,
        startedAt: DateTime.now(),
        completed: false,
      ),
    );
    if (_tripHistory.length > _tripHistoryLimit) {
      _tripHistory.removeRange(_tripHistoryLimit, _tripHistory.length);
    }
    unawaited(_persistTripHistory());
    notifyListeners();
  }

  void advanceNavigationStep() {
    if (!_isNavigating) return;
    if (_navigationStepIndex >= _selectedRoute.legs.length - 1) {
      finishNavigation();
      return;
    }
    _navigationStepIndex++;
    _selectedLegIndex = _navigationStepIndex;
    notifyListeners();
  }

  void finishNavigation() {
    if (!_isNavigating) return;
    _isNavigating = false;
    if (_tripHistory.isNotEmpty &&
        _routeSignature(_tripHistory.first.route) ==
            _routeSignature(_selectedRoute)) {
      _tripHistory[0] = _tripHistory.first.copyWith(completed: true);
    }
    unawaited(_persistTripHistory());
    _selectedLegIndex = null;
    notifyListeners();
  }

  Future<void> toggleSavedPlace(Place place) async {
    final existingIndex = _savedPlaces.indexWhere(
      (saved) => saved.id == place.id,
    );
    if (existingIndex >= 0) {
      _savedPlaces.removeAt(existingIndex);
    } else {
      _savedPlaces.add(place);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _savedPlacesKey,
      _savedPlaces.map(_serializePlace).toList(),
    );
  }

  Future<void> recordRecentPlace(Place place) async {
    _recentPlaces
      ..removeWhere((recent) => recent.id == place.id)
      ..insert(0, place);
    if (_recentPlaces.length > 10) {
      _recentPlaces.removeRange(10, _recentPlaces.length);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _recentPlacesKey,
      _recentPlaces.map(_serializePlace).toList(),
    );
  }

  Future<void> clearRecentPlaces() async {
    if (_recentPlaces.isEmpty) return;
    _recentPlaces.clear();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentPlacesKey, const []);
  }

  Future<void> _persistSavedRoutes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _savedRoutesKey,
      _savedRoutes
          .map(
            (route) => _serializeRoute(
              route,
              savedAt: _savedRouteSavedAt[_routeSignature(route)],
            ),
          )
          .toList(growable: false),
    );
  }

  Future<void> _persistTripHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _tripHistoryKey,
      _tripHistory
          .map(
            (item) => jsonEncode({
              'route': jsonDecode(_serializeRoute(item.route)),
              'startedAt': item.startedAt.toIso8601String(),
              'completed': item.completed,
            }),
          )
          .toList(growable: false),
    );
  }

  Iterable<DemoRoute> _decodePersistedRoutes(List<String> values) sync* {
    for (final value in values) {
      final route = _decodeRoute(value);
      if (route != null) yield route;
    }
  }

  Iterable<TripHistoryItem> _decodePersistedTripHistory(
    List<String> values,
  ) sync* {
    for (final value in values) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is! Map<String, dynamic>) continue;
        final routeValue = decoded['route'];
        final startedAtValue = decoded['startedAt'];
        final completedValue = decoded['completed'];
        if (routeValue is! Map<String, dynamic> ||
            startedAtValue is! String ||
            completedValue is! bool) {
          continue;
        }
        final route = _decodeRoute(jsonEncode(routeValue));
        final startedAt = DateTime.tryParse(startedAtValue);
        if (route == null || startedAt == null) continue;
        yield TripHistoryItem(
          route: route,
          startedAt: startedAt,
          completed: completedValue,
        );
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
  }

  DateTime? _decodeSavedRouteSavedAt(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return null;
      final savedAt = decoded['savedAt'];
      return savedAt is String ? DateTime.tryParse(savedAt) : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Map<String, Object?> _serializeLatLng(LatLng point) => {
    'latitude': point.latitude,
    'longitude': point.longitude,
  };

  Map<String, Object?> _serializeSegment(Segment segment) => {
    'transportMode': segment.transportMode,
    'origin': segment.origin,
    'destination': segment.destination,
    'direction': segment.direction,
    'estimatedMinutes': segment.estimatedMinutes,
    'fare': segment.fare,
    'originPlace': segment.originPlace == null
        ? null
        : jsonDecode(_serializePlace(segment.originPlace!)),
    'destinationPlace': segment.destinationPlace == null
        ? null
        : jsonDecode(_serializePlace(segment.destinationPlace!)),
    'stops': segment.stops,
    'walkingDistance': segment.walkingDistance,
    'geometry': segment.geometry?.map(_serializeLatLng).toList(),
    'intermediateStops': segment.intermediateStops
        .map((place) => jsonDecode(_serializePlace(place)))
        .toList(),
    'fareQuote': segment.fareQuote == null
        ? null
        : _serializeFareQuote(segment.fareQuote!),
    'geometryIsApproximate': segment.geometryIsApproximate,
    'geometryIsRoutedApproximation': segment.geometryIsRoutedApproximation,
    'waitMinutes': segment.waitMinutes,
    'routeName': segment.routeName,
    'routeCode': segment.routeCode,
    'serviceStatus': segment.serviceStatus,
    'startName': segment.startName,
    'endName': segment.endName,
    'distanceMeters': segment.distanceMeters,
    'instructions': segment.instructions,
    'durationAvailable': segment.durationAvailable,
    'fareAvailable': segment.fareAvailable,
  };

  Segment? _decodeSegment(Map<String, dynamic> decoded) {
    final transportMode = decoded['transportMode'];
    final origin = decoded['origin'];
    final destination = decoded['destination'];
    final direction = decoded['direction'];
    final estimatedMinutes = decoded['estimatedMinutes'];
    final fare = decoded['fare'];
    if (transportMode is! String ||
        origin is! String ||
        destination is! String ||
        direction is! String ||
        estimatedMinutes is! int ||
        fare is! num) {
      return null;
    }
    final intermediateValue = decoded['intermediateStops'];
    final intermediateStops = <Place>[
      if (intermediateValue is List)
        for (final value in intermediateValue) ?_decodePlaceMap(value),
    ];
    final fareQuoteValue = decoded['fareQuote'];
    final fareQuote = fareQuoteValue is Map<String, dynamic>
        ? _decodeFareQuote(fareQuoteValue)
        : null;
    final geometry = _decodeLatLngList(decoded['geometry']);
    return Segment(
      transportMode: transportMode,
      origin: origin,
      destination: destination,
      direction: direction,
      estimatedMinutes: estimatedMinutes,
      fare: fare.toDouble(),
      originPlace: _decodePlaceMap(decoded['originPlace']),
      destinationPlace: _decodePlaceMap(decoded['destinationPlace']),
      stops: decoded['stops'] is int ? decoded['stops'] as int : null,
      walkingDistance: decoded['walkingDistance'] is int
          ? decoded['walkingDistance'] as int
          : null,
      geometry: geometry,
      intermediateStops: intermediateStops,
      fareQuote: fareQuote,
      geometryIsApproximate: decoded['geometryIsApproximate'] == true,
      geometryIsRoutedApproximation:
          decoded['geometryIsRoutedApproximation'] == true,
      waitMinutes: decoded['waitMinutes'] is int
          ? decoded['waitMinutes'] as int
          : null,
      routeName: decoded['routeName'] is String
          ? decoded['routeName'] as String
          : direction,
      routeCode: decoded['routeCode'] is String
          ? decoded['routeCode'] as String
          : null,
      serviceStatus: decoded['serviceStatus'] is String
          ? decoded['serviceStatus'] as String
          : null,
      startName: decoded['startName'] is String
          ? decoded['startName'] as String
          : origin,
      endName: decoded['endName'] is String
          ? decoded['endName'] as String
          : destination,
      distanceMeters: decoded['distanceMeters'] is int
          ? decoded['distanceMeters'] as int
          : null,
      instructions: decoded['instructions'] is String
          ? decoded['instructions'] as String
          : null,
      durationAvailable: decoded['durationAvailable'] != false,
      fareAvailable: decoded['fareAvailable'] != false,
    );
  }

  Map<String, Object?> _serializeFareQuote(FareQuote quote) => {
    'regular': quote.regular,
    'student': quote.student,
    'senior': quote.senior,
    'pwd': quote.pwd,
    'source': quote.source,
    'effectiveDate': quote.effectiveDate,
    'note': quote.note,
    'fareRange': quote.fareRange?.toJson(),
  };

  FareQuote? _decodeFareQuote(Map<String, dynamic> decoded) {
    final source = decoded['source'];
    if (source is! String) return null;
    return FareQuote(
      regular: decoded['regular'] is num
          ? (decoded['regular'] as num).toDouble()
          : null,
      student: decoded['student'] is num
          ? (decoded['student'] as num).toDouble()
          : null,
      senior: decoded['senior'] is num
          ? (decoded['senior'] as num).toDouble()
          : null,
      pwd: decoded['pwd'] is num ? (decoded['pwd'] as num).toDouble() : null,
      source: source,
      effectiveDate: decoded['effectiveDate'] is String
          ? decoded['effectiveDate'] as String
          : null,
      note: decoded['note'] is String ? decoded['note'] as String : null,
      fareRange: _decodeFareRange(decoded['fareRange']),
    );
  }

  FareRange? _decodeFareRange(Object? value) {
    if (value is! Map) return null;
    try {
      return FareRange.fromJson(Map<String, dynamic>.from(value));
    } on FormatException {
      return null;
    }
  }

  List<LatLng>? _decodeLatLngList(Object? value) {
    if (value is! List) return null;
    final points = <LatLng>[];
    for (final entry in value) {
      if (entry is! Map) return null;
      final latitude = entry['latitude'];
      final longitude = entry['longitude'];
      if (latitude is! num || longitude is! num) return null;
      points.add(LatLng(latitude.toDouble(), longitude.toDouble()));
    }
    return List<LatLng>.unmodifiable(points);
  }

  String _serializeRoute(DemoRoute route, {DateTime? savedAt}) => jsonEncode({
    'id': route.id,
    'label': route.label,
    'title': route.title,
    'savedAt': savedAt?.toIso8601String(),
    'estimatedMinutes': route.estimatedMinutes,
    'totalFare': route.totalFare,
    'transfers': route.transfers,
    'walkingDistance': route.walkingDistance,
    'isRecommended': route.isRecommended,
    'tags': route.tags.toList(),
    'originPlace': route.originPlace == null
        ? null
        : jsonDecode(_serializePlace(route.originPlace!)),
    'destinationPlace': route.destinationPlace == null
        ? null
        : jsonDecode(_serializePlace(route.destinationPlace!)),
    'geometry': route.geometry?.map(_serializeLatLng).toList(),
    'faresByPassengerType': route.faresByPassengerType,
    'fareRange': route.fareRange?.toJson(),
    'departureTime': route.departureTime?.toIso8601String(),
    'waitingMinutes': route.waitingMinutes,
    'headwayEstimateAvailable': route.headwayEstimateAvailable,
    'dataSource': route.dataSource,
    'durationAvailable': route.durationAvailable,
    'legs': route.legs.map(_serializeSegment).toList(),
  });

  DemoRoute? _decodeRoute(String value) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) return null;
      final id = decoded['id'];
      final label = decoded['label'];
      final title = decoded['title'];
      final estimatedMinutes = decoded['estimatedMinutes'];
      final totalFare = decoded['totalFare'];
      final transfers = decoded['transfers'];
      final walkingDistance = decoded['walkingDistance'];
      final isRecommended = decoded['isRecommended'];
      if (id is! String ||
          label is! String ||
          title is! String ||
          estimatedMinutes is! int ||
          totalFare is! num ||
          transfers is! int ||
          walkingDistance is! int ||
          isRecommended is! bool) {
        return null;
      }
      final legsValue = decoded['legs'];
      if (legsValue is! List) return null;
      final legs = <Segment>[];
      for (final legValue in legsValue) {
        if (legValue is! Map<String, dynamic>) return null;
        final leg = _decodeSegment(legValue);
        if (leg == null) return null;
        legs.add(leg);
      }
      final originPlace = _decodePlaceMap(decoded['originPlace']);
      final destinationPlace = _decodePlaceMap(decoded['destinationPlace']);
      final tagsValue = decoded['tags'];
      final tags = tagsValue is List
          ? tagsValue.whereType<String>().toSet()
          : const <String>{};
      final faresValue = decoded['faresByPassengerType'];
      final fares = faresValue is Map
          ? <String, double>{
              for (final entry in faresValue.entries)
                if (entry.key is String && entry.value is num)
                  entry.key as String: (entry.value as num).toDouble(),
            }
          : null;
      final departureValue = decoded['departureTime'];
      final departureTime = departureValue is String
          ? DateTime.tryParse(departureValue)
          : null;
      return DemoRoute(
        id: id,
        label: label,
        title: title,
        legs: legs,
        estimatedMinutes: estimatedMinutes,
        totalFare: totalFare.toDouble(),
        transfers: transfers,
        walkingDistance: walkingDistance,
        isRecommended: isRecommended,
        tags: tags,
        originPlace: originPlace,
        destinationPlace: destinationPlace,
        geometry: _decodeLatLngList(decoded['geometry']),
        faresByPassengerType: fares,
        fareRange: _decodeFareRange(decoded['fareRange']),
        departureTime: departureTime,
        waitingMinutes: decoded['waitingMinutes'] is int
            ? decoded['waitingMinutes'] as int
            : 0,
        headwayEstimateAvailable: decoded['headwayEstimateAvailable'] == true,
        dataSource: decoded['dataSource'] is String
            ? decoded['dataSource'] as String
            : null,
        durationAvailable: decoded['durationAvailable'] != false,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  List<Place> _placesByIds(List<String> ids) {
    final placesById = {for (final place in mockPlaces) place.id: place};
    return [
      for (final value in ids) ?(placesById[value] ?? _decodePlace(value)),
    ];
  }

  String _serializePlace(Place place) => jsonEncode({
    'id': place.id,
    'name': place.name,
    'area': place.area,
    'type': place.type.name,
    'latitude': place.location.latitude,
    'longitude': place.location.longitude,
    'transportModes': place.transportModes,
    'accessibility': place.accessibility,
    'distanceKm': place.distanceKm,
  });

  Place? _decodePlaceMap(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    return _decodePlace(jsonEncode(value));
  }

  Place? _decodePlace(String value) {
    if (!value.trimLeft().startsWith('{')) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Stored place is not an object.');
      }
      final id = decoded['id'];
      final name = decoded['name'];
      final area = decoded['area'];
      final typeName = decoded['type'];
      final latitude = decoded['latitude'];
      final longitude = decoded['longitude'];
      final transportModes = decoded['transportModes'];
      final accessibility = decoded['accessibility'];
      final distanceKm = decoded['distanceKm'];
      if (id is! String ||
          id.isEmpty ||
          name is! String ||
          name.isEmpty ||
          area is! String ||
          area.isEmpty ||
          typeName is! String ||
          latitude is! num ||
          !latitude.isFinite ||
          longitude is! num ||
          !longitude.isFinite ||
          (transportModes != null &&
              (transportModes is! List ||
                  transportModes.any((mode) => mode is! String))) ||
          (accessibility != null && accessibility is! String) ||
          (distanceKm != null &&
              (distanceKm is! num || !distanceKm.isFinite))) {
        throw const FormatException('Stored place has invalid fields.');
      }
      final type = PlaceType.values.firstWhere(
        (candidate) => candidate.name == typeName,
        orElse: () =>
            throw const FormatException('Stored place has an unknown type.'),
      );
      final point = LatLng(latitude.toDouble(), longitude.toDouble());
      if (point.latitude < -90 ||
          point.latitude > 90 ||
          point.longitude < -180 ||
          point.longitude > 180) {
        throw const FormatException('Stored place has invalid coordinates.');
      }
      return Place(
        id: id,
        name: name,
        area: area,
        type: type,
        location: point,
        transportModes: transportModes == null
            ? const []
            : List<String>.unmodifiable(transportModes.whereType<String>()),
        accessibility: accessibility is String ? accessibility : null,
        distanceKm: distanceKm is num ? distanceKm.toDouble() : null,
      );
    } on FormatException catch (error) {
      debugPrint('QuickRoute skipped an invalid saved place: $error');
      return null;
    }
  }

  void setOriginPlace(Place? place) {
    if (_placeChanged(_originPlace, place)) {
      _preferredApiRouteId = null;
      _showRouteDetails = false;
      _resetDepartureForNewTrip();
    }
    _originPlace = place;
    _updateRoutes();
  }

  void setDestinationPlace(Place? place) {
    if (_placeChanged(_destinationPlace, place)) {
      _preferredApiRouteId = null;
      _showRouteDetails = false;
      _resetDepartureForNewTrip();
    }
    _destinationPlace = place;
    _updateRoutes();
  }

  bool _placeChanged(Place? current, Place? next) =>
      current?.id != next?.id || current?.location != next?.location;

  void _resetDepartureForNewTrip() {
    _departureChangedBeforePreferencesLoad = true;
    if (_selectedDepartureTime == null) return;
    _selectedDepartureTime = null;
    _departureChoice = 'Leave now';
  }

  void setPreviewPlace(Place? place) {
    if (_previewPlace?.id == place?.id &&
        _previewPlace?.location == place?.location) {
      return;
    }
    _previewPlace = place;
    notifyListeners();
  }

  void _updateRoutes() {
    _apiRoutesRequestId++;
    _isApiRouteLoading = false;
    _apiRouteNotice = null;
    _routeGeometryRequestId++;
    _isRouteGeometryLoading = false;
    _routeGeometryNotice = null;
    final origin = _originPlace;
    final destination = _destinationPlace;
    if (origin == null || destination == null) {
      _routes = const [];
      _modeRoutes = const [];
      _selectedRoute = _emptyRoute;
      _selectedLegIndex = null;
      _isNavigating = false;
      _navigationStepIndex = 0;
      _routeSource = 'Local GTFS';
      notifyListeners();
      return;
    }
    final previousSignature = _routeSignature(_selectedRoute);
    if (origin.id == destination.id ||
        _distanceMeters(origin.location, destination.location) < 10) {
      _routes = const [];
      _modeRoutes = const [];
      _selectedRoute = _emptyRoute;
      _selectedLegIndex = null;
      _isNavigating = false;
      _navigationStepIndex = 0;
      _routeSource = 'Local GTFS';
      notifyListeners();
      return;
    }

    final planner = _gtfsPlanner;
    if (planner == null) {
      final walkingRoute = _walkingAlternative(origin, destination);
      _routes = [walkingRoute];
      _modeRoutes = _routes;
      _selectedRoute = walkingRoute;
      _routeSource = _transitPlanner.isConfigured
          ? 'Backend API'
          : 'Walking only';
      notifyListeners();
      _tryLoadApiRoutes(origin, destination);
      return;
    }
    final outsidePlaces = <String>[
      if (LocalGtfsPlanner.maximumSnapDistanceMeters <= 0 ||
          planner.nearestStopDistanceMeters(origin.location) >
              LocalGtfsPlanner.maximumSnapDistanceMeters)
        origin.name,
      if (LocalGtfsPlanner.maximumSnapDistanceMeters <= 0 ||
          planner.nearestStopDistanceMeters(destination.location) >
              LocalGtfsPlanner.maximumSnapDistanceMeters)
        destination.name,
    ];
    if (outsidePlaces.isNotEmpty) {
      final walkingRoute = _walkingAlternative(origin, destination);
      _routes = [walkingRoute];
      _modeRoutes = _routes;
      _selectedRoute = walkingRoute;
      _selectedLegIndex = null;
      _isNavigating = false;
      _navigationStepIndex = 0;
      _routeSource = 'Walking only';
      _apiRouteNotice =
          '${outsidePlaces.join(' and ')} ${outsidePlaces.length == 1 ? 'is' : 'are'} '
          'outside the supported transit area. Showing a walking alternative; '
          'transit routes require locations within '
          '${LocalGtfsPlanner.maximumSnapDistanceMeters} metres of a GTFS stop.';
      notifyListeners();
      return;
    }

    final candidates = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: _maximumWalkingDistance,
      departureTime: _departureTimeForChoice(),
      allowedModes: _preferredTransportModes,
    );
    final walkingRoute = _walkingAlternative(origin, destination);
    _modeRoutes = [...candidates, walkingRoute];
    _routeSource = candidates.isNotEmpty
        ? _transitPlanner.isConfigured
              ? 'Local GTFS fallback'
              : 'Local GTFS'
        : _transitPlanner.isConfigured
        ? 'Backend API'
        : 'Walking only';

    String? previousRanking;
    for (final ranking in const ['Optimal', 'Fastest', 'Cheapest']) {
      if (_selectedRoute.tags.contains(ranking)) {
        previousRanking = ranking;
        break;
      }
    }
    final rankedRoutes = _rankAndOrderRoutes([
      ...candidates,
      walkingRoute,
    ], passengerType: _passengerType);
    _routes = _withWalkingFallback(
      rankedRoutes,
      walkingRoute,
      transitFallbacks: candidates,
    );
    _selectedRoute = rankedRoutes.firstWhere(
      (route) => route.tags.contains(previousRanking ?? 'Optimal'),
      orElse: () => _routes.firstWhere(
        (route) => _routeSignature(route) == previousSignature,
        orElse: () =>
            rankedRoutes.isNotEmpty ? rankedRoutes.first : walkingRoute,
      ),
    );
    if (_isNavigating && _routeSignature(_selectedRoute) != previousSignature) {
      _isNavigating = false;
      _navigationStepIndex = 0;
    }
    _selectedLegIndex = null;
    notifyListeners();
    if (_selectedRoute.id != _emptyRoute.id) _loadSelectedRouteGeometry();
    _tryLoadApiRoutes(origin, destination);
  }

  Future<void> _tryLoadApiRoutes(Place origin, Place destination) async {
    if (!_transitPlanner.isConfigured) return;
    final requestId = ++_apiRoutesRequestId;
    _isApiRouteLoading = true;
    _apiRouteNotice = null;
    if (_routes.isEmpty) _routeSource = 'Backend API';
    notifyListeners();
    try {
      final plan = await _transitPlanner.planRoute(
        origin: origin.location,
        destination: destination.location,
        departureTime: _departureTimeForChoice(),
      );
      if (_isDisposed || requestId != _apiRoutesRequestId) return;
      final uniqueApiRoutes = <TransitApiRoute>[];
      final apiRouteSignatures = <String>{};
      for (final route in plan.routes) {
        if (apiRouteSignatures.add(_apiRouteSignature(route))) {
          uniqueApiRoutes.add(route);
        }
      }
      final apiRoutes = <DemoRoute>[
        for (var index = 0; index < uniqueApiRoutes.length; index++)
          _mapApiRoute(
            plan,
            uniqueApiRoutes[index],
            origin,
            destination,
            index,
          ),
      ];
      final modeCompatibleRoutes = apiRoutes
          .where(_matchesPreferredModes)
          .toList(growable: false);
      final walkingCompatibleRoutes = modeCompatibleRoutes
          .where(
            (route) =>
                route.legs.every((leg) => leg.transportMode == 'Walk') ||
                route.walkingDistance <= _maximumWalkingDistance.round(),
          )
          .toList(growable: false);
      final matchingRoutes = walkingCompatibleRoutes;
      if (matchingRoutes.isEmpty) {
        _isApiRouteLoading = false;
        final walkingRoute = _walkingAlternative(origin, destination);
        final localTransitRoutes = _routes
            .where(_hasTransitLeg)
            .toList(growable: false);
        _apiRouteNotice = plan.routes.isEmpty
            ? 'No routes were found for this trip at the selected time. The '
                  '2013–2015 GTFS feed may have incomplete service coverage. '
                  'Try another departure time or nearby stops. Showing a '
                  'walking alternative.'
            : modeCompatibleRoutes.isEmpty
            ? 'Routes were found, but none match your selected transit modes. '
                  'Try enabling more modes or nearby stops. Showing a walking '
                  'alternative.'
            : 'Routes were found, but access or exit walking exceeds your '
                  'maximum. Increase the walking limit in Settings or choose '
                  'stops closer to transit. Showing a walking alternative.';
        if (localTransitRoutes.isNotEmpty) {
          _routes = _withWalkingFallback(localTransitRoutes, walkingRoute);
          _modeRoutes = _routes;
          _selectedRoute = localTransitRoutes.first;
          _apiRouteNotice = '$_apiRouteNotice Showing local GTFS fallback.';
          _routeSource = 'Local GTFS fallback';
        } else {
          _routes = [walkingRoute];
          _modeRoutes = _routes;
          _selectedRoute = walkingRoute;
          _routeSource = 'Walking only';
        }
        _selectedLegIndex = null;
        _loadSelectedRouteGeometry();
        notifyListeners();
        return;
      }
      final walkingRoute = _walkingAlternative(origin, destination);
      final rankedRoutes = _rankAndOrderRoutes([
        ...matchingRoutes,
        walkingRoute,
      ], passengerType: _passengerType);
      _routes = _withWalkingFallback(
        rankedRoutes,
        walkingRoute,
        transitFallbacks: matchingRoutes,
      );
      _modeRoutes = _routes;
      _selectedRoute = rankedRoutes.firstWhere(
        (route) => route.id == _preferredApiRouteId,
        orElse: () => rankedRoutes.firstWhere(
          (route) => route.id == _selectedRoute.id,
          orElse: () => rankedRoutes.first,
        ),
      );
      _preferredApiRouteId = null;
      _routeSource = 'Backend API';
      _isApiRouteLoading = false;
      _apiRouteNotice = null;
      _selectedLegIndex = null;
      notifyListeners();
      _loadSelectedRouteGeometry();
    } on TransitApiUnsupportedAreaException catch (error) {
      if (_isDisposed || requestId != _apiRoutesRequestId) return;
      final walkingRoute = _walkingAlternative(origin, destination);
      _routes = [walkingRoute];
      _modeRoutes = _routes;
      _selectedRoute = walkingRoute;
      _selectedLegIndex = null;
      _isNavigating = false;
      _navigationStepIndex = 0;
      _isApiRouteLoading = false;
      _apiRouteNotice = '${error.message} Showing a walking alternative.';
      _routeSource = 'Walking only';
      _loadSelectedRouteGeometry();
      notifyListeners();
    } on TransitApiException catch (error) {
      if (_isDisposed || requestId != _apiRoutesRequestId) return;
      _isApiRouteLoading = false;
      final hasLocalFallback = _routes.any(_hasTransitLeg);
      _apiRouteNotice = hasLocalFallback
          ? 'Backend unavailable. Showing local GTFS fallback. ${error.message}'
          : 'Backend unavailable. Showing a walking alternative. ${error.message}';
      _routeSource = hasLocalFallback ? 'Local GTFS fallback' : 'Walking only';
      notifyListeners();
    } on FormatException catch (error) {
      if (_isDisposed || requestId != _apiRoutesRequestId) return;
      _isApiRouteLoading = false;
      final hasLocalFallback = _routes.any(_hasTransitLeg);
      _apiRouteNotice = hasLocalFallback
          ? 'Invalid backend route data. Showing local GTFS fallback. ${error.message}'
          : 'Invalid backend route data. Showing a walking alternative. ${error.message}';
      _routeSource = hasLocalFallback ? 'Local GTFS fallback' : 'Walking only';
      notifyListeners();
    }
  }

  bool _hasTransitLeg(DemoRoute route) =>
      route.legs.any((leg) => leg.transportMode != 'Walk');

  List<DemoRoute> _withWalkingFallback(
    List<DemoRoute> routes,
    DemoRoute walkingRoute, {
    Iterable<DemoRoute> transitFallbacks = const [],
  }) {
    final results = [...routes];
    if (!results.any((route) => route.id == walkingRoute.id)) {
      results.add(walkingRoute);
    }
    if (!results.any(_hasTransitLeg)) {
      for (final route in transitFallbacks) {
        if (_hasTransitLeg(route)) {
          results.add(route);
          break;
        }
      }
    }
    return results;
  }

  List<DemoRoute> _rankAndOrderRoutes(
    Iterable<DemoRoute> candidates, {
    required String passengerType,
  }) {
    final uniqueRoutes = <DemoRoute>[];
    final seenSignatures = <String>{};
    for (final route in candidates) {
      if (seenSignatures.add(_candidateRouteSignature(route))) {
        uniqueRoutes.add(route);
      }
    }
    if (uniqueRoutes.isEmpty) return const [];

    final routesBySignature = {
      for (final route in uniqueRoutes) _candidateRouteSignature(route): route,
    };
    final labelsBySignature = <String, Set<String>>{};
    final orderedWinnerSignatures = <String>[];

    void addWinner(DemoRoute? route, String label) {
      if (route == null) return;
      final signature = _candidateRouteSignature(route);
      labelsBySignature.putIfAbsent(signature, () => {}).add(label);
      if (!orderedWinnerSignatures.contains(signature)) {
        orderedWinnerSignatures.add(signature);
      }
    }

    final optimalCandidates = uniqueRoutes
        .where(
          (route) =>
              _hasTransitLeg(route) &&
              route.durationAvailable &&
              route.fareForPassenger(passengerType) != null,
        )
        .toList(growable: false);
    final optimalRoutes = rankRoutes(
      optimalCandidates,
      passengerType: passengerType,
    ).where((route) => route.tags.contains('Optimal'));
    final optimalRoute = optimalRoutes.isEmpty ? null : optimalRoutes.first;
    final fastestCandidates = uniqueRoutes
        .where((route) => route.durationAvailable)
        .toList(growable: false);
    final fastestTransitCandidates = uniqueRoutes
        .where((route) => _hasTransitLeg(route) && route.durationAvailable)
        .toList(growable: false);
    final fastestRoute = _fastestRoute(fastestCandidates);
    final fastestTransitRoute = _fastestRoute(fastestTransitCandidates);
    final cheapestCandidates = uniqueRoutes
        .where(
          (route) =>
              _hasTransitLeg(route) &&
              route.fareForPassenger(passengerType) != null,
        )
        .toList(growable: false);
    final estimatedFareCandidates = uniqueRoutes
        .where((route) {
          final range = route.fareRangeForPassenger(passengerType);
          return _hasTransitLeg(route) &&
              range?.status == 'provisional' &&
              range?.minimum != null;
        })
        .toList(growable: false);

    addWinner(optimalRoute, 'Optimal');
    addWinner(fastestRoute, 'Fastest');
    if (fastestRoute != null &&
        !_hasTransitLeg(fastestRoute) &&
        fastestTransitRoute != null &&
        fastestRoute.totalMinutes < fastestTransitRoute.totalMinutes) {
      addWinner(fastestTransitRoute, 'Fastest transit');
    }
    addWinner(_cheapestRoute(cheapestCandidates, passengerType), 'Cheapest');
    addWinner(
      _lowestEstimatedFareRoute(estimatedFareCandidates, passengerType),
      'Lowest estimated fare',
    );

    if (orderedWinnerSignatures.isEmpty) return [uniqueRoutes.first];
    return [
      for (final signature in orderedWinnerSignatures)
        _routeWithRankLabels(
          routesBySignature[signature]!,
          labelsBySignature[signature] ?? const {},
        ),
    ];
  }

  DemoRoute? _fastestRoute(List<DemoRoute> candidates) {
    if (candidates.isEmpty) return null;
    return candidates.reduce(
      (a, b) => a.totalMinutes <= b.totalMinutes ? a : b,
    );
  }

  DemoRoute? _cheapestRoute(List<DemoRoute> candidates, String passengerType) {
    if (candidates.isEmpty) return null;
    return candidates.reduce((a, b) {
      final aFare = a.fareForPassenger(passengerType)!;
      final bFare = b.fareForPassenger(passengerType)!;
      return aFare <= bFare ? a : b;
    });
  }

  DemoRoute? _lowestEstimatedFareRoute(
    List<DemoRoute> candidates,
    String passengerType,
  ) {
    if (candidates.isEmpty) return null;
    return candidates.reduce((a, b) {
      final aMinimum = a.fareRangeForPassenger(passengerType)!.minimum!;
      final bMinimum = b.fareRangeForPassenger(passengerType)!.minimum!;
      if (aMinimum != bMinimum) return aMinimum < bMinimum ? a : b;
      return a.totalMinutes <= b.totalMinutes ? a : b;
    });
  }

  DemoRoute _routeWithRankLabels(DemoRoute route, Set<String> rankings) {
    const rankingLabels = {
      'Optimal',
      'Fastest',
      'Fastest transit',
      'Cheapest',
      'Lowest estimated fare',
    };
    final tags = route.tags.difference(rankingLabels)..addAll(rankings);
    final label = const [
      'Optimal',
      'Fastest',
      'Fastest transit',
      'Cheapest',
      'Lowest estimated fare',
    ].firstWhere(rankings.contains, orElse: () => route.label);
    return route.copyWith(
      label: label,
      isRecommended: rankings.contains('Optimal'),
      tags: Set.unmodifiable(tags),
    );
  }

  String _apiRouteSignature(TransitApiRoute route) {
    if (route.rides.isEmpty) return 'route:${route.id}';
    return route.rides
        .map(
          (ride) =>
              '${ride.route.id}:${ride.boardingStop.id}>'
              '${ride.alightingStop.id}',
        )
        .join('|');
  }

  String _candidateRouteSignature(DemoRoute route) {
    if (route.legs.isEmpty) return 'route:${route.id}';
    return route.legs
        .map(
          (leg) =>
              '${leg.transportMode}:${leg.routeName.trim().toLowerCase()}:'
              '${leg.originPlace?.id ?? leg.startName.trim().toLowerCase()}>'
              '${leg.destinationPlace?.id ?? leg.endName.trim().toLowerCase()}',
        )
        .join('|');
  }

  bool _matchesPreferredModes(DemoRoute route) =>
      _preferredTransportModes.isEmpty ||
      route.legs.every((leg) {
        if (leg.transportMode == 'Walk') return true;
        final mode = switch (leg.transportMode) {
          'LRT-1' => 'LRT-1',
          'LRT-2' => 'LRT-2',
          'Jeepney' => 'Jeepney',
          'Bus' || 'City bus (PUB)' => 'City bus (PUB)',
          _ => leg.transportMode,
        };
        return _preferredTransportModes.contains(mode);
      });

  DemoRoute _mapApiRoute(
    TransitApiPlan plan,
    TransitApiRoute apiRoute,
    Place origin,
    Place destination,
    int index,
  ) {
    final fares = <String, double>{};
    const passengerNames = {
      'regular': 'Regular',
      'student': 'Student',
      'senior': 'Senior',
      'pwd': 'PWD',
    };
    for (final entry in apiRoute.faresByPassenger.entries) {
      final passenger = passengerNames[entry.key.toLowerCase()];
      if (passenger != null) fares[passenger] = entry.value;
    }
    if (apiRoute.totalFare != null) {
      fares.putIfAbsent('Regular', () => apiRoute.totalFare!);
    }
    final hasPerLegQuotes =
        apiRoute.rides.isNotEmpty &&
        apiRoute.rides.every((ride) => ride.fareQuote != null);
    if (hasPerLegQuotes) {
      for (final entry in passengerNames.entries) {
        final legFares = [
          for (final ride in apiRoute.rides)
            ride.fareQuote!.faresByPassenger[entry.key],
        ];
        final knownFares = legFares.whereType<double>().toList();
        if (knownFares.length == apiRoute.rides.length) {
          fares[entry.value] = knownFares.fold<double>(
            0,
            (total, fare) => total + fare,
          );
        }
      }
    }
    final source = '${plan.dataSource} • ${plan.feedVintage}';
    final singleRideFareQuote = apiRoute.rides.length == 1
        ? _fareQuoteFromRoute(plan, fares)
        : null;
    var accessMeters = 0;
    var egressMeters = 0;
    final hasSeparateWalkingDistances =
        apiRoute.accessWalkingDistanceMeters != null &&
        apiRoute.egressWalkingDistanceMeters != null;
    if (hasSeparateWalkingDistances) {
      accessMeters = apiRoute.accessWalkingDistanceMeters!;
      egressMeters = apiRoute.egressWalkingDistanceMeters!;
    } else if (apiRoute.rides.isNotEmpty &&
        apiRoute.walkingDistanceMeters > 0) {
      final firstStop = apiRoute.rides.first.boardingStop;
      final lastStop = apiRoute.rides.last.alightingStop;
      final accessGap = _distanceMeters(origin.location, firstStop.location);
      final egressGap = _distanceMeters(
        lastStop.location,
        destination.location,
      );
      final gapTotal = accessGap + egressGap;
      if (gapTotal > 0) {
        // The API provides combined access/egress distance, so split by endpoint gaps.
        accessMeters = (apiRoute.walkingDistanceMeters * accessGap / gapTotal)
            .round();
        egressMeters = apiRoute.walkingDistanceMeters - accessMeters;
      }
    }
    final rideDurationsKnown = apiRoute.rides.every(
      (ride) => ride.estimatedMinutes != null,
    );
    final rideAndWaitMinutes = apiRoute.rides.fold<int>(
      0,
      (total, ride) =>
          total + (ride.estimatedMinutes ?? 0) + (ride.waitMinutes ?? 0),
    );
    final transferWalkMinutes = apiRoute.transferWalks.fold<int>(
      0,
      (total, walk) => total + walk.estimatedMinutes,
    );
    int? legacyWalkingMinutes;
    if (apiRoute.estimatedMinutes != null && rideDurationsKnown) {
      legacyWalkingMinutes =
          apiRoute.estimatedMinutes! - rideAndWaitMinutes - transferWalkMinutes;
      if (legacyWalkingMinutes < 0) {
        throw const FormatException(
          'Route total is shorter than its ride and wait durations.',
        );
      }
    }
    final walkingMetersTotal = accessMeters + egressMeters;
    int accessWalkingMinutes;
    int egressWalkingMinutes;
    if (hasSeparateWalkingDistances) {
      accessWalkingMinutes = (accessMeters / 75).ceil();
      egressWalkingMinutes = (egressMeters / 75).ceil();
      if (legacyWalkingMinutes != null &&
          accessWalkingMinutes + egressWalkingMinutes != legacyWalkingMinutes) {
        throw const FormatException(
          'Route total does not match its access and egress walking durations.',
        );
      }
    } else {
      final totalWalkingMinutes =
          legacyWalkingMinutes ?? (walkingMetersTotal / 75).ceil();
      if (walkingMetersTotal == 0) {
        accessWalkingMinutes = 0;
        egressWalkingMinutes = 0;
      } else {
        accessWalkingMinutes =
            (totalWalkingMinutes * accessMeters / walkingMetersTotal).round();
        egressWalkingMinutes = totalWalkingMinutes - accessWalkingMinutes;
      }
    }
    final legs = <Segment>[];
    if (accessMeters > 0) {
      final firstStop = apiRoute.rides.first.boardingStop;
      legs.add(
        Segment(
          transportMode: 'Walk',
          origin: origin.name,
          destination: firstStop.name,
          direction: 'Walk to ${firstStop.name}',
          estimatedMinutes: accessWalkingMinutes,
          fare: 0,
          originPlace: origin,
          destinationPlace: _placeFromTransitStop(firstStop),
          walkingDistance: accessMeters,
          geometry: [origin.location, firstStop.location],
          geometryIsApproximate: true,
          routeName: 'Walk',
          startName: origin.name,
          endName: firstStop.name,
          durationAvailable: true,
          distanceMeters: accessMeters,
        ),
      );
    }
    for (var rideIndex = 0; rideIndex < apiRoute.rides.length; rideIndex++) {
      final ride = apiRoute.rides[rideIndex];
      legs.add(
        Segment(
          transportMode: ride.route.modeLabel,
          origin: ride.boardingStop.name,
          destination: ride.alightingStop.name,
          direction: ride.route.longName.isEmpty
              ? ride.route.shortName
              : ride.route.longName,
          estimatedMinutes: ride.estimatedMinutes ?? 0,
          waitMinutes: ride.waitMinutes,
          fare:
              ride.fareQuote?.faresByPassenger['regular'] ??
              (apiRoute.rides.length == 1 ? fares['Regular'] : null) ??
              0,
          fareQuote: _fareQuoteFromApi(ride.fareQuote) ?? singleRideFareQuote,
          fareAvailable:
              (ride.fareQuote?.faresByPassenger.isNotEmpty ?? false) ||
              (apiRoute.rides.length == 1 && fares.isNotEmpty),
          originPlace: _placeFromTransitStop(ride.boardingStop),
          destinationPlace: _placeFromTransitStop(ride.alightingStop),
          stops: ride.stopCount,
          geometry:
              ride.geometry ??
              [ride.boardingStop.location, ride.alightingStop.location],
          geometryIsApproximate:
              ride.geometryIsApproximate || ride.geometry == null,
          routeName: ride.route.id,
          routeCode: ride.route.shortName,
          startName: ride.boardingStop.name,
          endName: ride.alightingStop.name,
          intermediateStops: [
            for (final stop in ride.stops)
              if (stop.id != ride.boardingStop.id &&
                  stop.id != ride.alightingStop.id)
                _placeFromTransitStop(stop),
          ],
          serviceStatus: ride.serviceStatus,
          durationAvailable: ride.estimatedMinutes != null,
        ),
      );
      for (final transferWalk in apiRoute.transferWalks.where(
        (walk) => walk.afterRideIndex == rideIndex,
      )) {
        legs.add(
          Segment(
            transportMode: 'Walk',
            origin: transferWalk.fromStop.name,
            destination: transferWalk.toStop.name,
            direction: 'Walk to ${transferWalk.toStop.name}',
            estimatedMinutes: transferWalk.estimatedMinutes,
            fare: 0,
            originPlace: _placeFromTransitStop(transferWalk.fromStop),
            destinationPlace: _placeFromTransitStop(transferWalk.toStop),
            walkingDistance: transferWalk.distanceMeters,
            geometry: [
              transferWalk.fromStop.location,
              transferWalk.toStop.location,
            ],
            geometryIsApproximate: true,
            routeName: 'Walk',
            startName: transferWalk.fromStop.name,
            endName: transferWalk.toStop.name,
            durationAvailable: true,
            distanceMeters: transferWalk.distanceMeters,
          ),
        );
      }
    }
    if (egressMeters > 0) {
      final lastStop = apiRoute.rides.last.alightingStop;
      legs.add(
        Segment(
          transportMode: 'Walk',
          origin: lastStop.name,
          destination: destination.name,
          direction: 'Walk to ${destination.name}',
          estimatedMinutes: egressWalkingMinutes,
          fare: 0,
          originPlace: _placeFromTransitStop(lastStop),
          destinationPlace: destination,
          walkingDistance: egressMeters,
          geometry: [lastStop.location, destination.location],
          geometryIsApproximate: true,
          routeName: 'Walk',
          startName: lastStop.name,
          endName: destination.name,
          durationAvailable: true,
          distanceMeters: egressMeters,
        ),
      );
    }
    final calculatedDurationMinutes = totalRouteDurationMinutes(legs);
    if (apiRoute.estimatedMinutes != null &&
        rideDurationsKnown &&
        calculatedDurationMinutes != apiRoute.estimatedMinutes) {
      throw const FormatException(
        'Route total does not match its walking, wait, and ride components.',
      );
    }
    return RouteOption(
      id: apiRoute.id,
      label: 'Backend API · Route ${index + 1}',
      title: _displayApiRouteTitle(apiRoute.rides, apiRoute.title),
      legs: List.unmodifiable(legs),
      estimatedMinutes: calculatedDurationMinutes,
      totalFare: fares['Regular'] ?? 0,
      transfers: apiRoute.transfers,
      walkingDistance: apiRoute.walkingDistanceMeters,
      isRecommended: false,
      tags: const {'Backend API'},
      originPlace: origin,
      destinationPlace: destination,
      geometry: [for (final leg in legs) ...leg.path],
      faresByPassengerType: fares,
      fareRange: apiRoute.fareRange,
      departureTime: _departureTimeForChoice(),
      waitingMinutes: apiRoute.rides.fold<int>(
        0,
        (total, ride) => total + (ride.waitMinutes ?? 0),
      ),
      dataSource: '$source • ${plan.disclaimer}',
      durationAvailable: apiRoute.estimatedMinutes != null,
    );
  }

  String _displayApiRouteTitle(List<TransitRide> rides, String fallback) {
    if (rides.isEmpty) return fallback;
    return rides
        .map((ride) {
          final mode = ride.route.modeLabel.trim();
          final routeName = ride.route.shortName.trim();
          final modeKey = mode.toLowerCase().replaceAll(
            RegExp(r'[^a-z0-9]'),
            '',
          );
          final routeKey = routeName.toLowerCase().replaceAll(
            RegExp(r'[^a-z0-9]'),
            '',
          );
          return routeName.isEmpty || routeKey == modeKey
              ? mode
              : '$mode $routeName';
        })
        .join(' + ');
  }

  Place _placeFromTransitStop(TransitStop stop) => Place(
    id: stop.id,
    name: stop.name,
    area: 'Manila',
    type: PlaceType.stop,
    location: stop.location,
  );

  FareQuote? _fareQuoteFromApi(TransitApiFareQuote? quote) {
    if (quote == null) return null;
    final fares = quote.faresByPassenger;
    if (fares.isEmpty && quote.fareRange == null) return null;
    return FareQuote(
      regular: fares['regular'],
      student: fares['student'],
      senior: fares['senior'],
      pwd: fares['pwd'],
      source: quote.source ?? 'Fare source unavailable',
      effectiveDate: quote.effectiveDate,
      note:
          quote.note ??
          quote.fareRange?.note ??
          'Fare unavailable for this mode or stop pair.',
      verificationStatus: quote.verificationStatus,
      fareRange: quote.fareRange,
    );
  }

  Future<void> _loadTransitData() async {
    try {
      _gtfsPlanner = await _gtfsLoader();
    } on TransitDataException catch (error) {
      _transitDataError = error.message;
      debugPrint('GTFS data unavailable: ${error.message}');
    } on Exception catch (error) {
      _transitDataError = 'Local transit data could not be loaded: $error';
      debugPrint('GTFS data unavailable: $error');
    }
    if (_isDisposed) return;
    _isTransitDataLoading = false;
    _updateRoutes();
  }

  Future<void> retryTransitData() {
    _isTransitDataLoading = true;
    _transitDataError = null;
    notifyListeners();
    _transitDataReady = _loadTransitData();
    return _transitDataReady;
  }

  int _distanceMeters(LatLng first, LatLng second) =>
      const Distance().as(LengthUnit.Meter, first, second).round();

  DemoRoute _walkingAlternative(Place origin, Place destination) {
    final distanceMeters = _distanceMeters(
      origin.location,
      destination.location,
    );
    final durationMinutes = (distanceMeters / 75).ceil();
    final walkingLeg = Segment(
      transportMode: 'Walk',
      origin: origin.name,
      destination: destination.name,
      direction: 'Walk to ${destination.name}',
      estimatedMinutes: durationMinutes,
      fare: 0,
      originPlace: origin,
      destinationPlace: destination,
      walkingDistance: distanceMeters,
      geometry: [origin.location, destination.location],
      geometryIsApproximate: true,
      routeName: 'Walk',
      startName: origin.name,
      endName: destination.name,
      distanceMeters: distanceMeters,
      instructions: 'Walk to ${destination.name}.',
      fareAvailable: false,
    );
    return DemoRoute(
      id: 'walk-${origin.id}-${destination.id}',
      label: 'Walking alternative',
      title: 'Walk entire route',
      legs: [walkingLeg],
      estimatedMinutes: durationMinutes,
      totalFare: 0,
      transfers: 0,
      walkingDistance: distanceMeters,
      isRecommended: false,
      tags: const {'Walking'},
      originPlace: origin,
      destinationPlace: destination,
      geometry: [origin.location, destination.location],
      faresByPassengerType: const {},
      departureTime: _departureTimeForChoice(),
      dataSource: 'Walking distance and time are estimates.',
    );
  }

  Future<void> _loadSelectedRouteGeometry() async {
    final requestId = ++_routeGeometryRequestId;
    final route = _selectedRoute;
    if (!hasActiveTrip || route.id == _emptyRoute.id) return;

    _isRouteGeometryLoading = true;
    _routeGeometryNotice = null;
    notifyListeners();

    var hasFailure = false;
    String? failureMessage;
    final legs = <TransportLeg>[];
    for (final leg in route.legs) {
      final isWalking = leg.transportMode == 'Walk';
      final profile = isWalking ? OsrmProfile.walking : null;
      final path = leg.path;
      if (profile == null || path.length < 2) {
        legs.add(leg);
        continue;
      }
      try {
        final result = await _routeGeometryService.routeThrough(
          origin: path.first,
          waypoints: const [],
          destination: path.last,
          profile: profile,
        );
        final routedDistance = result.distanceMeters.round();
        final routedMinutes = (result.durationSeconds / 60).ceil();
        legs.add(
          leg.copyWith(
            geometry: result.geometry,
            geometryIsApproximate: false,
            estimatedMinutes: routedMinutes,
            walkingDistance: routedDistance,
            distanceMeters: routedDistance,
            durationAvailable: true,
          ),
        );
      } on OsrmRoutingException catch (error) {
        hasFailure = true;
        failureMessage ??= error.message;
        legs.add(leg);
      }
      if (requestId != _routeGeometryRequestId) return;
    }

    if (requestId != _routeGeometryRequestId) return;
    final updatedRoute = route.copyWith(
      legs: legs,
      geometry: _joinedGeometry(legs),
      estimatedMinutes: totalRouteDurationMinutes(legs),
      walkingDistance: legs
          .where((leg) => leg.transportMode == 'Walk')
          .fold<int>(0, (total, leg) => total + leg.distanceMeters),
    );
    _routes = [
      for (final candidate in _routes)
        if (candidate.id == route.id) updatedRoute else candidate,
    ];
    _selectedRoute = updatedRoute;
    _isRouteGeometryLoading = false;
    final geometryNotices = <String>[
      if (hasFailure)
        'Some walking lines are approximate because OSRM is unavailable'
            '${failureMessage == null ? '.' : ': $failureMessage'}',
      if (legs.any(
        (leg) => leg.transportMode != 'Walk' && leg.geometryIsApproximate,
      ))
        'Transit geometry is unavailable for some segments; only stop markers are shown.',
    ];
    _routeGeometryNotice = geometryNotices.isEmpty
        ? null
        : geometryNotices.join(' ');
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _routeGeometryRequestId++;
    _apiRoutesRequestId++;
    _transitPlanner.close();
    super.dispose();
  }

  DateTime _departureTimeForChoice() {
    return _selectedDepartureTime ?? _clock();
  }

  DateTime _dateTimeForClock(DateTime date, RegExpMatch match) {
    var hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    final isPm = match.group(3)!.toUpperCase() == 'PM';
    if (hour == 12) hour = 0;
    if (isPm) hour += 12;
    return DateTime(date.year, date.month, date.day, hour, minute);
  }

  void _setDepartureDisplay(DateTime departure) {
    _selectedDepartureTime = departure;
    final month = const [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ][departure.month - 1];
    final hour12 = departure.hour % 12 == 0 ? 12 : departure.hour % 12;
    final minute = departure.minute.toString().padLeft(2, '0');
    final period = departure.hour < 12 ? 'AM' : 'PM';
    final date = departure.year == _clock().year
        ? '$month ${departure.day}'
        : '$month ${departure.day}, ${departure.year}';
    _departureChoice = '$date · $hour12:$minute $period';
  }

  String _routeSignature(DemoRoute route) {
    final stops = route.legs
        .map(
          (leg) =>
              '${leg.transportMode}:${leg.originPlace?.id ?? leg.origin}>'
              '${leg.destinationPlace?.id ?? leg.destination}',
        )
        .join('|');
    return '$stops|${route.estimatedMinutes}|'
        '${route.totalFare.toStringAsFixed(2)}|${route.walkingDistance}';
  }

  List<LatLng> _joinedGeometry(List<TransportLeg> legs) {
    final points = <LatLng>[];
    for (final leg in legs) {
      for (final point in leg.geometry ?? const <LatLng>[]) {
        if (points.isEmpty ||
            points.last.latitude != point.latitude ||
            points.last.longitude != point.longitude) {
          points.add(point);
        }
      }
    }
    return points;
  }

  static const _supportedModes = [
    'LRT-1',
    'LRT-2',
    'Jeepney',
    'City bus (PUB)',
  ];

  Future<void> setPassengerType(String value) async {
    if (_routeSource == 'Backend API') {
      _preferredApiRouteId = _selectedRoute.id;
    }
    _passengerType = _canonicalPassengerType(value);
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_passengerKey, _passengerType);
  }

  Future<void> setPreferredTransport(String value) async {
    final modes = switch (value) {
      'LRT' => {'LRT-1', 'LRT-2'},
      'Jeep / E-jeep' => {'Jeepney'},
      'Bus' => {'City bus (PUB)'},
      _ => _preferredTransportModes,
    };
    await setPreferredTransports(modes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_transportKey, value);
  }

  Future<void> setPreferredTransports(Set<String> values) async {
    final unknown = values.difference(_supportedModes.toSet());
    if (unknown.isNotEmpty) {
      throw ArgumentError.value(values, 'values', 'Unsupported transport mode');
    }
    _preferredTransportModes = Set.from(values);
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _transportModesKey,
      _preferredTransportModes.toList()..sort(),
    );
  }

  Future<void> setDepartureChoice(String value) async {
    _departureChangedBeforePreferencesLoad = true;
    if (value == 'Leave now') {
      _selectedDepartureTime = null;
      _departureChoice = value;
    } else {
      final match = RegExp(
        r'(\d{1,2}):(\d{2})\s*(AM|PM)$',
        caseSensitive: false,
      ).firstMatch(value.trim());
      if (match == null) {
        throw ArgumentError.value(value, 'value', 'Invalid departure time.');
      }
      final departure = _dateTimeForClock(_clock(), match);
      _setDepartureDisplay(departure);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_departureKey, departure.toIso8601String());
      _updateRoutes();
      return;
    }
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_departureKey, value);
  }

  Future<void> setDepartureTime(DateTime value) async {
    _departureChangedBeforePreferencesLoad = true;
    _setDepartureDisplay(value);
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_departureKey, value.toIso8601String());
  }

  Future<void> setMaximumWalkingDistance(double value) async {
    _maximumWalkingDistance = value;
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_walkingKey, value);
  }

  Future<void> setLanguage(String value) async {
    _language = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_languageKey, value);
  }

  Future<void> setSimpleMap(bool value) async {
    _simpleMap = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_simpleMapKey, value);
  }

  Future<void> setTextSize(String value) async {
    if (!const ['System', '100%', '115%', '130%', '150%'].contains(value)) {
      throw ArgumentError.value(value, 'value', 'Unsupported text size');
    }
    _textSize = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_textSizeKey, value);
  }

  Future<void> setHighContrast(bool value) =>
      _setAccessibilityBool(_highContrastKey, value, (value) {
        _highContrast = value;
      });

  Future<void> setReduceMotion(bool value) =>
      _setAccessibilityBool(_reduceMotionKey, value, (value) {
        _reduceMotion = value;
      });

  Future<void> setLargeTouchTargets(bool value) =>
      _setAccessibilityBool(_largeTouchTargetsKey, value, (value) {
        _largeTouchTargets = value;
      });

  Future<void> setColourBlindSafeRoutes(bool value) =>
      _setAccessibilityBool(_colourBlindRoutesKey, value, (value) {
        _colourBlindSafeRoutes = value;
      });

  Future<void> setStepFreeRoutes(bool value) =>
      _setAccessibilityBool(_stepFreeRoutesKey, value, (value) {
        _stepFreeRoutes = value;
      });

  Future<void> setRouteListView(bool value) =>
      _setAccessibilityBool(_routeListViewKey, value, (value) {
        _routeListView = value;
      });

  Future<void> setNavigationAlerts(String value) async {
    if (!const ['Voice', 'Vibration', 'Both'].contains(value)) {
      throw ArgumentError.value(value, 'value', 'Unsupported alert mode');
    }
    _navigationAlerts = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_navigationAlertsKey, value);
  }

  Future<void> setJourneyNotifications(bool value) async {
    _journeyNotifications = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_journeyNotificationsKey, value);
  }

  Future<void> _setAccessibilityBool(
    String key,
    bool value,
    void Function(bool value) update,
  ) async {
    update(value);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }
}

class QuickRouteScope extends InheritedNotifier<QuickRouteState> {
  const QuickRouteScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  static QuickRouteState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<QuickRouteScope>()?.notifier;

  static QuickRouteState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<QuickRouteScope>();
    assert(scope != null, 'QuickRouteScope not found in widget tree');
    return scope!.notifier!;
  }
}

String _canonicalPassengerType(String value) => switch (value) {
  'Regular' || 'Student' || 'Senior' || 'PWD' => value,
  'PWD / Senior' || 'PWD / Senior Citizen' => 'PWD',
  _ => throw ArgumentError.value(value, 'value', 'Unsupported passenger type'),
};
