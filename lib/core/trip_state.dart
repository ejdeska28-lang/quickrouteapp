import 'package:flutter/widgets.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/mock_places.dart';
import '../data/place_repository.dart';
import '../data/mock_routes.dart' hide DemoRoute, TransportLeg;
import '../services/osrm_routing_service.dart';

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

const demoRoutes = <DemoRoute>[
  DemoRoute(
    id: 'fastest',
    label: 'FASTEST',
    title: 'Fastest',
    estimatedMinutes: 28,
    totalFare: 24,
    transfers: 1,
    walkingDistance: 480,
    isRecommended: true,
    legs: [
      TransportLeg(
        transportMode: 'Walk',
        origin: 'Sampaloc, Manila',
        destination: 'Bambang LRT-1 Station',
        direction: 'Walk toward Bambang Station',
        estimatedMinutes: 8,
        fare: 0,
        walkingDistance: 480,
      ),
      TransportLeg(
        transportMode: 'LRT-1',
        origin: 'Bambang',
        destination: 'Central Terminal',
        direction: 'Southbound toward Baclaran',
        estimatedMinutes: 12,
        fare: 15,
        stops: 4,
      ),
      TransportLeg(
        transportMode: 'Jeepney',
        origin: 'Central Terminal',
        destination: 'Pedro Gil',
        direction: 'Westbound along Taft Avenue',
        estimatedMinutes: 8,
        fare: 9,
        stops: 3,
      ),
    ],
  ),
  DemoRoute(
    id: 'cheapest',
    label: 'CHEAPEST',
    title: 'Cheapest',
    estimatedMinutes: 39,
    totalFare: 18,
    transfers: 2,
    walkingDistance: 620,
    isRecommended: false,
    legs: [
      TransportLeg(
        transportMode: 'Walk',
        origin: 'Sampaloc, Manila',
        destination: 'Jeepney stop',
        direction: 'Walk toward the nearest jeepney stop',
        estimatedMinutes: 10,
        fare: 0,
        walkingDistance: 620,
      ),
      TransportLeg(
        transportMode: 'Jeepney',
        origin: 'LRT España',
        destination: 'Rizal Avenue',
        direction: 'Southbound',
        estimatedMinutes: 14,
        fare: 9,
        stops: 5,
      ),
      TransportLeg(
        transportMode: 'Jeepney',
        origin: 'Rizal Avenue',
        destination: 'Pedro Gil',
        direction: 'Westbound along Taft Avenue',
        estimatedMinutes: 15,
        fare: 9,
        stops: 6,
      ),
    ],
  ),
  DemoRoute(
    id: 'least-walking',
    label: 'LEAST WALKING',
    title: 'Least Walking',
    estimatedMinutes: 34,
    totalFare: 26,
    transfers: 0,
    walkingDistance: 350,
    isRecommended: false,
    legs: [
      TransportLeg(
        transportMode: 'Walk',
        origin: 'Sampaloc, Manila',
        destination: 'Bambang LRT-1 Station',
        direction: 'Walk toward Bambang Station',
        estimatedMinutes: 6,
        fare: 0,
        walkingDistance: 350,
      ),
      TransportLeg(
        transportMode: 'LRT-1',
        origin: 'Bambang',
        destination: 'Pedro Gil',
        direction: 'Southbound toward Baclaran',
        estimatedMinutes: 28,
        fare: 26,
        stops: 8,
      ),
    ],
  ),
];

class QuickRouteState extends ChangeNotifier {
  QuickRouteState({RouteGeometryService? routeGeometryService})
    : _routeGeometryService = routeGeometryService ?? OsrmRoutingService() {
    _updateRoutes();
    _load();
  }

  final RouteGeometryService _routeGeometryService;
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
  static const _routeListViewKey = 'quickroute.accessibility.routeListView';
  static const _departureKey = 'quickroute.departure';
  static const _savedPlacesKey = 'quickroute.savedPlaces';
  static const _recentPlacesKey = 'quickroute.recentPlaces';

  String _passengerType = 'Regular';
  Set<String> _preferredTransportModes = {
    'LRT-1',
    'Jeepney',
    'E-jeep',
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
  bool _routeListView = false;
  String _departureChoice = 'Leave now';
  int? _selectedLegIndex;
  int _navigationStepIndex = 0;
  bool _isNavigating = false;
  bool _showRouteDetails = false;
  final List<TripHistoryItem> _tripHistory = [];
  final List<DemoRoute> _savedRoutes = [];
  final List<Place> _savedPlaces = MockPlaceRepository(places: mockPlaces)
      .getSavedPlaces();
  final List<Place> _recentPlaces = MockPlaceRepository(places: mockPlaces)
      .getRecentPlaces();
  Place? _originPlace;
  Place? _destinationPlace;
  Place? _previewPlace;
  int _homeRecenterVersion = 0;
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
  bool get routeListView => _routeListView;
  String get departureChoice => _departureChoice;
  bool get isNavigating => _isNavigating;
  bool get isRouteGeometryLoading => _isRouteGeometryLoading;
  String? get routeGeometryNotice => _routeGeometryNotice;
  bool get showRouteDetails => _showRouteDetails;
  int get navigationStepIndex => _navigationStepIndex;
  List<TripHistoryItem> get tripHistory => List.unmodifiable(_tripHistory);
  List<DemoRoute> get savedRoutes => List.unmodifiable(_savedRoutes);
  List<Place> get savedPlaces => List.unmodifiable(_savedPlaces);
  List<Place> get recentPlaces => List.unmodifiable(_recentPlaces);
  int? get selectedLegIndex => _selectedLegIndex;
  Place? get originPlace => _originPlace;
  Place? get destinationPlace => _destinationPlace;
  Place? get previewPlace => _previewPlace;
  int get homeRecenterVersion => _homeRecenterVersion;
  bool get hasPlannedTrip => _originPlace != null && _destinationPlace != null;
  bool get hasActiveTrip => hasPlannedTrip && _routes.isNotEmpty;
  String get origin => _originPlace?.name ?? 'Starting point';
  String get destination => _destinationPlace?.name ?? 'Destination';
  List<LatLng> get selectedRouteGeometry =>
      hasActiveTrip ? _selectedRoute.geometry ?? const [] : const [];

  double get selectedFare => fareFor(_selectedRoute.totalFare);

  double fareFor(double regularFare) => _passengerType == 'Regular'
      ? regularFare
      : (regularFare * 0.8).roundToDouble();

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _passengerType = prefs.getString(_passengerKey) ?? 'Regular';
    final storedModes = prefs.getStringList(_transportModesKey);
    if (storedModes != null) {
      _preferredTransportModes = storedModes.toSet();
    } else {
      _preferredTransportModes = switch (prefs.getString(_transportKey)) {
        'LRT' => {'LRT-1'},
        'Jeep / E-jeep' => {'Jeepney', 'E-jeep'},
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
    _routeListView = prefs.getBool(_routeListViewKey) ?? false;
    _departureChoice = prefs.getString(_departureKey) ?? 'Leave now';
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
    _updateRoutes();
  }

  void selectRoute(DemoRoute route) {
    DemoRoute? matchingRoute;
    for (final candidate in _routes) {
      if (candidate.id == route.id) {
        matchingRoute = candidate;
        break;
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

  void toggleSavedRoute(DemoRoute route) {
    final savedIndex = _savedRoutes.indexWhere(
      (savedRoute) => _routeSignature(savedRoute) == _routeSignature(route),
    );
    if (savedIndex >= 0) {
      _savedRoutes.removeAt(savedIndex);
    } else {
      _savedRoutes.add(route);
    }
    notifyListeners();
  }

  void swapLocations() {
    final origin = _originPlace;
    _originPlace = _destinationPlace;
    _destinationPlace = origin;
    _updateRoutes();
  }

  void clearTrip() {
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
    final sampaloc = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    if (_originPlace == null) {
      notifyListeners();
      return;
    }
    _isNavigating = false;
    _navigationStepIndex = 0;
    _originPlace = sampaloc;
    _updateRoutes();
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
      _savedPlaces.map((saved) => saved.id).toList(),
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
      _recentPlaces.map((recent) => recent.id).toList(),
    );
  }

  Future<void> clearRecentPlaces() async {
    if (_recentPlaces.isEmpty) return;
    _recentPlaces.clear();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentPlacesKey, const []);
  }

  List<Place> _placesByIds(List<String> ids) {
    final placesById = {for (final place in mockPlaces) place.id: place};
    return [for (final id in ids) ?placesById[id]];
  }

  void setOriginPlace(Place? place) {
    if (_originPlace?.id != place?.id) _showRouteDetails = false;
    _originPlace = place;
    _updateRoutes();
  }

  void setDestinationPlace(Place? place) {
    if (_destinationPlace?.id != place?.id) _showRouteDetails = false;
    _destinationPlace = place;
    _updateRoutes();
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
      notifyListeners();
      return;
    }

    final modeOptions =
        [
              for (final mode in _supportedModes)
                ?_buildModeRoute(origin, destination, mode),
            ]
            .where((route) => route.walkingDistance <= _maximumWalkingDistance)
            .toList();
    final mixedRoute = _buildMixedModeRoute(
      origin,
      destination,
      firstMode: 'City bus (PUB)',
      secondMode: 'Jeepney',
    );
    if (mixedRoute != null &&
        mixedRoute.walkingDistance <= _maximumWalkingDistance) {
      modeOptions.add(mixedRoute);
    }
    final tripDistance = const Distance().as(
      LengthUnit.Kilometer,
      origin.location,
      destination.location,
    );
    if (modeOptions.isEmpty &&
        tripDistance * 1000 <= _maximumWalkingDistance &&
        tripDistance <= 3.5) {
      modeOptions.add(_buildWalkingRoute(origin, destination));
    }
    _modeRoutes = modeOptions;

    final uniqueRoutes = <String, DemoRoute>{};
    for (final route in modeOptions) {
      uniqueRoutes.putIfAbsent(_routeSignature(route), () => route);
    }
    final generatedRoutes = generateMockRoutes(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: _maximumWalkingDistance,
      departureTime: _departureTimeForChoice(),
    );
    final candidates = generatedRoutes.isNotEmpty
        ? generatedRoutes
        : uniqueRoutes.values.toList();
    if (candidates.isEmpty) {
      _routes = const [];
      _selectedRoute = _emptyRoute;
      _selectedLegIndex = null;
      _isNavigating = false;
      _navigationStepIndex = 0;
      notifyListeners();
      return;
    }

    String? previousRanking;
    for (final ranking in const ['Optimal', 'Fastest', 'Cheapest']) {
      if (_selectedRoute.tags.contains(ranking)) {
        previousRanking = ranking;
        break;
      }
    }
    _routes = rankMockRoutes(candidates, passengerType: _passengerType);
    _selectedRoute = _routes.firstWhere(
      (route) => route.tags.contains(previousRanking ?? 'Optimal'),
      orElse: () => _routes.firstWhere(
        (route) => _routeSignature(route) == previousSignature,
        orElse: () => _routes.isEmpty ? _emptyRoute : _routes.first,
      ),
    );
    if (_isNavigating && _routeSignature(_selectedRoute) != previousSignature) {
      _isNavigating = false;
      _navigationStepIndex = 0;
    }
    _selectedLegIndex = null;
    notifyListeners();
    _loadSelectedRouteGeometry();
  }

  DemoRoute? _buildModeRoute(Place origin, Place destination, String mode) {
    final boardingOptions = _nearbyTransitPlaces(origin, mode);
    final alightingOptions = _nearbyTransitPlaces(destination, mode);
    final pairs =
        <
          ({
            Place boarding,
            Place alighting,
            int startWalk,
            int endWalk,
            double rideDistanceKm,
            int score,
          })
        >[];
    for (final boarding in boardingOptions) {
      for (final alighting in alightingOptions) {
        if (boarding.id == alighting.id) continue;
        final rideDistanceKm = const Distance().as(
          LengthUnit.Kilometer,
          boarding.location,
          alighting.location,
        );
        if (rideDistanceKm < 0.25) continue;
        final startWalk = _distanceMeters(origin.location, boarding.location);
        final endWalk = _distanceMeters(
          alighting.location,
          destination.location,
        );
        pairs.add((
          boarding: boarding,
          alighting: alighting,
          startWalk: startWalk,
          endWalk: endWalk,
          rideDistanceKm: rideDistanceKm,
          score: startWalk + endWalk,
        ));
      }
    }
    if (pairs.isEmpty) return null;
    pairs.sort((a, b) => a.score.compareTo(b.score));
    final pair = pairs.first;
    final boarding = pair.boarding;
    final alighting = pair.alighting;
    final startWalk = pair.startWalk;
    final endWalk = pair.endWalk;
    final transfer = _transferPlace(
      boarding.location,
      alighting.location,
      mode,
      excludedIds: {boarding.id, alighting.id},
      tripDistanceKm: pair.rideDistanceKm,
    );
    final rideStops = transfer == null
        ? [boarding, alighting]
        : [boarding, transfer, alighting];
    final rideLegs = <TransportLeg>[];
    var rideMinutes = 0;
    var totalFare = 0.0;
    for (var index = 0; index < rideStops.length - 1; index++) {
      final from = rideStops[index];
      final to = rideStops[index + 1];
      final segmentDistance = const Distance().as(
        LengthUnit.Kilometer,
        from.location,
        to.location,
      );
      final intermediateStops = _transitStopsAlong(
        from.location,
        to.location,
        mode: mode,
        excludedIds: {from.id, to.id},
      );
      final segmentStops = mode == 'LRT-1'
          ? intermediateStops.length + 1
          : (segmentDistance / 0.55).ceil().clamp(1, 20).toInt();
      final minutes = _rideMinutes(mode, segmentDistance, segmentStops);
      final fare = _rideFare(mode, segmentDistance, segmentStops);
      final geometry = _routeGeometry(
        from.location,
        to.location,
        mode: mode,
        intermediateStops: intermediateStops,
      );
      rideMinutes += minutes;
      totalFare += fare;
      rideLegs.add(
        TransportLeg(
          transportMode: mode,
          origin: from.name,
          destination: to.name,
          direction: _rideDirection(mode, from, to),
          estimatedMinutes: minutes,
          fare: fare,
          stops: segmentStops,
          originPlace: from,
          destinationPlace: to,
          geometry: geometry,
          intermediateStops: intermediateStops,
        ),
      );
    }

    final legs = <TransportLeg>[];
    if (startWalk >= _minimumAccessWalk) {
      final geometry = _routeGeometry(
        origin.location,
        boarding.location,
        mode: 'Walk',
      );
      legs.add(
        TransportLeg(
          transportMode: 'Walk',
          origin: origin.name,
          destination: boarding.name,
          direction: 'Walk to ${boarding.name}',
          estimatedMinutes: (startWalk / 70).ceil(),
          fare: 0,
          originPlace: origin,
          destinationPlace: boarding,
          walkingDistance: startWalk,
          geometry: geometry,
        ),
      );
    }
    legs.addAll(rideLegs);
    if (endWalk >= _minimumAccessWalk) {
      final geometry = _routeGeometry(
        alighting.location,
        destination.location,
        mode: 'Walk',
      );
      legs.add(
        TransportLeg(
          transportMode: 'Walk',
          origin: alighting.name,
          destination: destination.name,
          direction: 'Walk from ${alighting.name} to ${destination.name}',
          estimatedMinutes: (endWalk / 70).ceil(),
          fare: 0,
          originPlace: alighting,
          destinationPlace: destination,
          walkingDistance: endWalk,
          geometry: geometry,
        ),
      );
    }

    if (!_hasValidAccessWalks(legs)) return null;
    final walkingDistance = startWalk + endWalk;
    final waitMinutes = mode == 'LRT-1' ? 5 : 3;
    final transfers = rideLegs.length - 1;
    final walkingMinutes = legs
        .where((leg) => leg.transportMode == 'Walk')
        .fold<int>(0, (total, leg) => total + leg.estimatedMinutes);
    final totalMinutes =
        rideMinutes + walkingMinutes + waitMinutes + transfers * 4;
    final path = _joinedGeometry(legs);
    final route = DemoRoute(
      id: 'mode-${mode.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}',
      label: mode.toUpperCase(),
      title: '$mode option',
      legs: legs,
      estimatedMinutes: totalMinutes,
      totalFare: totalFare,
      transfers: transfers,
      walkingDistance: walkingDistance,
      isRecommended: false,
      originPlace: origin,
      destinationPlace: destination,
      geometry: path,
      tags: const {'Sample data'},
    );
    return _hasValidRoute(route, modes: {mode}) ? route : null;
  }

  DemoRoute? _buildMixedModeRoute(
    Place origin,
    Place destination, {
    required String firstMode,
    required String secondMode,
  }) {
    final boardings = _nearbyTransitPlaces(origin, firstMode);
    final alightings = _nearbyTransitPlaces(destination, secondMode);
    final transfers = mockPlaces.where(
      (place) =>
          (place.type == PlaceType.stop || place.type == PlaceType.station) &&
          _supportsMode(place, firstMode) &&
          _supportsMode(place, secondMode),
    );
    final tripLongitude =
        destination.location.longitude - origin.location.longitude;
    final tripLatitude =
        destination.location.latitude - origin.location.latitude;
    final tripLengthSquared =
        tripLongitude * tripLongitude + tripLatitude * tripLatitude;
    ({Place boarding, Place transfer, Place alighting, int walk})? best;
    for (final boarding in boardings) {
      for (final transfer in transfers) {
        if (transfer.id == boarding.id) continue;
        if (tripLengthSquared == 0) continue;
        final transferLongitude =
            transfer.location.longitude - origin.location.longitude;
        final transferLatitude =
            transfer.location.latitude - origin.location.latitude;
        final progress =
            (transferLongitude * tripLongitude +
                transferLatitude * tripLatitude) /
            tripLengthSquared;
        final offsetMeters =
            (transferLongitude * tripLatitude -
                    transferLatitude * tripLongitude)
                .abs() *
            111000;
        if (progress < 0.1 || progress > 0.9 || offsetMeters > 600) continue;
        for (final alighting in alightings) {
          if (alighting.id == boarding.id || alighting.id == transfer.id) {
            continue;
          }
          final startWalk = _distanceMeters(origin.location, boarding.location);
          final endWalk = _distanceMeters(
            alighting.location,
            destination.location,
          );
          final totalWalk = startWalk + endWalk;
          final firstLegDistance = const Distance().as(
            LengthUnit.Kilometer,
            boarding.location,
            transfer.location,
          );
          final secondLegDistance = const Distance().as(
            LengthUnit.Kilometer,
            transfer.location,
            alighting.location,
          );
          if (startWalk < _minimumAccessWalk ||
              startWalk > _maximumAccessWalk ||
              endWalk < _minimumAccessWalk ||
              endWalk > _maximumAccessWalk ||
              firstLegDistance < 0.25 ||
              secondLegDistance < 0.25 ||
              totalWalk > _maximumWalkingDistance) {
            continue;
          }
          final candidate = (
            boarding: boarding,
            transfer: transfer,
            alighting: alighting,
            walk: totalWalk,
          );
          if (best == null || candidate.walk < best.walk) best = candidate;
        }
      }
    }
    if (best == null) return null;

    final legs = <TransportLeg>[];
    final startWalk = _distanceMeters(origin.location, best.boarding.location);
    final endWalk = _distanceMeters(
      best.alighting.location,
      destination.location,
    );
    legs.add(
      TransportLeg(
        transportMode: 'Walk',
        origin: origin.name,
        destination: best.boarding.name,
        direction: 'Walk to ${best.boarding.name}',
        estimatedMinutes: (startWalk / 70).ceil(),
        fare: 0,
        walkingDistance: startWalk,
        originPlace: origin,
        destinationPlace: best.boarding,
        geometry: _routeGeometry(
          origin.location,
          best.boarding.location,
          mode: 'Walk',
        ),
      ),
    );
    var totalFare = 0.0;
    for (final (mode, from, to) in [
      (firstMode, best.boarding, best.transfer),
      (secondMode, best.transfer, best.alighting),
    ]) {
      final distanceKm = const Distance().as(
        LengthUnit.Kilometer,
        from.location,
        to.location,
      );
      if (distanceKm < 0.25) return null;
      final stops = _transitStopsAlong(
        from.location,
        to.location,
        mode: mode,
        excludedIds: {from.id, to.id},
      );
      final stopCount = stops.length + 1;
      final fare = _rideFare(mode, distanceKm, stopCount);
      totalFare += fare;
      legs.add(
        TransportLeg(
          transportMode: mode,
          origin: from.name,
          destination: to.name,
          direction: _rideDirection(mode, from, to),
          estimatedMinutes: _rideMinutes(mode, distanceKm, stopCount),
          fare: fare,
          stops: stopCount,
          originPlace: from,
          destinationPlace: to,
          geometry: _routeGeometry(
            from.location,
            to.location,
            mode: mode,
            intermediateStops: stops,
          ),
          intermediateStops: stops,
        ),
      );
    }
    legs.add(
      TransportLeg(
        transportMode: 'Walk',
        origin: best.alighting.name,
        destination: destination.name,
        direction: 'Walk from ${best.alighting.name} to ${destination.name}',
        estimatedMinutes: (endWalk / 70).ceil(),
        fare: 0,
        walkingDistance: endWalk,
        originPlace: best.alighting,
        destinationPlace: destination,
        geometry: _routeGeometry(
          best.alighting.location,
          destination.location,
          mode: 'Walk',
        ),
      ),
    );
    final minutes =
        legs.fold<int>(0, (total, leg) => total + leg.estimatedMinutes) + 7;
    final route = DemoRoute(
      id: 'mode-bus-jeepney',
      label: 'CITY BUS · JEEPNEY',
      title: 'City bus + Jeepney option',
      legs: legs,
      estimatedMinutes: minutes,
      totalFare: totalFare,
      transfers: 1,
      walkingDistance: best.walk,
      isRecommended: false,
      originPlace: origin,
      destinationPlace: destination,
      geometry: _joinedGeometry(legs),
      tags: const {'Sample data'},
    );
    return _hasValidRoute(route, modes: {firstMode, secondMode}) ? route : null;
  }

  DemoRoute _buildWalkingRoute(Place origin, Place destination) {
    final distance = _distanceMeters(origin.location, destination.location);
    final geometry = _routeGeometry(
      origin.location,
      destination.location,
      mode: 'Walk',
    );
    final leg = TransportLeg(
      transportMode: 'Walk',
      origin: origin.name,
      destination: destination.name,
      direction: 'Walk to ${destination.name}',
      estimatedMinutes: (distance / 70).ceil(),
      fare: 0,
      walkingDistance: distance,
      originPlace: origin,
      destinationPlace: destination,
      geometry: geometry,
    );
    return DemoRoute(
      id: 'mode-walk',
      label: 'WALK',
      title: 'Walking route',
      legs: [leg],
      estimatedMinutes: leg.estimatedMinutes,
      totalFare: 0,
      transfers: 0,
      walkingDistance: distance,
      isRecommended: false,
      originPlace: origin,
      destinationPlace: destination,
      geometry: geometry,
      tags: const {'Sample data'},
    );
  }

  List<Place> _nearbyTransitPlaces(Place endpoint, String mode) {
    final candidates = <({Place place, int distance})>[];
    for (final place in mockPlaces) {
      if ((place.type != PlaceType.station && place.type != PlaceType.stop) ||
          !_supportsMode(place, mode)) {
        continue;
      }
      final distance = _distanceMeters(endpoint.location, place.location);
      if (distance >= _minimumAccessWalk && distance <= _maximumAccessWalk) {
        candidates.add((place: place, distance: distance));
      }
    }
    candidates.sort((a, b) => a.distance.compareTo(b.distance));
    return candidates.map((candidate) => candidate.place).toList();
  }

  Place? _transferPlace(
    LatLng origin,
    LatLng destination,
    String mode, {
    required Set<String> excludedIds,
    required double tripDistanceKm,
  }) {
    if (tripDistanceKm < 4.5 || mode == 'LRT-1') return null;
    final dx = destination.longitude - origin.longitude;
    final dy = destination.latitude - origin.latitude;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) return null;
    final candidates = <({Place place, double progress, double offset})>[];
    for (final place in mockPlaces) {
      if (excludedIds.contains(place.id) ||
          place.type != PlaceType.stop ||
          !_supportsMode(place, mode)) {
        continue;
      }
      final px = place.location.longitude - origin.longitude;
      final py = place.location.latitude - origin.latitude;
      final progress = (px * dx + py * dy) / lengthSquared;
      if (progress < 0.3 || progress > 0.7) continue;
      final offsetMeters = (px * dy - py * dx).abs() * 111000;
      if (offsetMeters > 300) continue;
      candidates.add((place: place, progress: progress, offset: offsetMeters));
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.offset.compareTo(b.offset));
    return candidates.first.place;
  }

  List<Place> _transitStopsAlong(
    LatLng origin,
    LatLng destination, {
    required String mode,
    required Set<String> excludedIds,
  }) {
    final dx = destination.longitude - origin.longitude;
    final dy = destination.latitude - origin.latitude;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) return const [];
    final ranked = <({Place place, double progress, double offset})>[];
    for (final place in mockPlaces) {
      if (excludedIds.contains(place.id) ||
          (place.type != PlaceType.station && place.type != PlaceType.stop) ||
          !_supportsMode(place, mode)) {
        continue;
      }
      final px = place.location.longitude - origin.longitude;
      final py = place.location.latitude - origin.latitude;
      final progress = (px * dx + py * dy) / lengthSquared;
      if (progress <= 0.08 || progress >= 0.92) continue;
      final offsetMeters = (px * dy - py * dx).abs() * 111000;
      if (offsetMeters > 300) continue;
      ranked.add((place: place, progress: progress, offset: offsetMeters));
    }
    ranked.sort((a, b) => a.progress.compareTo(b.progress));
    return ranked.map((entry) => entry.place).toList();
  }

  List<LatLng> _routeGeometry(
    LatLng origin,
    LatLng destination, {
    required String mode,
    List<Place> intermediateStops = const [],
  }) {
    final dx = destination.longitude - origin.longitude;
    final dy = destination.latitude - origin.latitude;
    final lengthSquared = dx * dx + dy * dy;
    final anchors = <({LatLng location, double progress, double offset})>[];
    if (lengthSquared > 0) {
      for (final place in mockPlaces) {
        if (!_streetWaypointIds.contains(place.id)) continue;
        final px = place.location.longitude - origin.longitude;
        final py = place.location.latitude - origin.latitude;
        final progress = (px * dx + py * dy) / lengthSquared;
        if (progress <= 0.06 || progress >= 0.94) continue;
        final offsetMeters = (px * dy - py * dx).abs() * 111000;
        if (offsetMeters <= 350) {
          anchors.add((
            location: place.location,
            progress: progress,
            offset: offsetMeters,
          ));
        }
      }
    }
    anchors.sort((a, b) {
      final offsetOrder = a.offset.compareTo(b.offset);
      return offsetOrder == 0 ? a.progress.compareTo(b.progress) : offsetOrder;
    });
    final selectedAnchors = anchors.take(mode == 'LRT-1' ? 3 : 2).toList()
      ..sort((a, b) => a.progress.compareTo(b.progress));
    final orderedPoints = <({LatLng location, double progress})>[
      for (final anchor in selectedAnchors)
        (location: anchor.location, progress: anchor.progress),
      for (final stop in intermediateStops)
        if (lengthSquared > 0)
          (
            location: stop.location,
            progress:
                ((stop.location.longitude - origin.longitude) * dx +
                    (stop.location.latitude - origin.latitude) * dy) /
                lengthSquared,
          ),
    ]..sort((a, b) => a.progress.compareTo(b.progress));
    final points = <LatLng>[origin];
    for (final point in orderedPoints) {
      if (points.last != point.location) points.add(point.location);
    }
    if (points.last != destination) points.add(destination);
    return points;
  }

  bool _hasValidAccessWalks(List<TransportLeg> legs) {
    if (legs.isEmpty ||
        legs.first.transportMode != 'Walk' ||
        legs.last.transportMode != 'Walk') {
      return false;
    }
    for (final leg in [legs.first, legs.last]) {
      final distance = leg.walkingDistance;
      if (distance == null ||
          distance < _minimumAccessWalk ||
          distance > _maximumAccessWalk) {
        return false;
      }
    }
    return true;
  }

  bool _hasValidRoute(DemoRoute route, {required Set<String> modes}) {
    if (route.originPlace == null ||
        route.destinationPlace == null ||
        route.legs.length < 3 ||
        route.legs.first.transportMode != 'Walk' ||
        route.legs.last.transportMode != 'Walk') {
      return false;
    }
    if (!_hasValidAccessWalks(route.legs)) return false;
    final rideLegs = route.legs
        .where((leg) => leg.transportMode != 'Walk')
        .toList();
    if (rideLegs.isEmpty ||
        rideLegs.any(
          (leg) =>
              !modes.contains(leg.transportMode) ||
              leg.originPlace == null ||
              leg.destinationPlace == null ||
              leg.originPlace!.id == leg.destinationPlace!.id,
        )) {
      return false;
    }
    final totalWalking = route.legs
        .where((leg) => leg.transportMode == 'Walk')
        .fold<int>(0, (total, leg) => total + (leg.walkingDistance ?? 0));
    final totalFare = rideLegs.fold<double>(
      0,
      (total, leg) => total + leg.fare,
    );
    final rideMode = rideLegs.first.transportMode;
    final expectedMinutes =
        route.legs.fold<int>(0, (total, leg) => total + leg.estimatedMinutes) +
        (rideMode == 'LRT-1' ? 5 : 3) +
        route.transfers * 4;
    return route.geometry != null &&
        route.geometry!.length >= 2 &&
        route.geometry!.first == route.originPlace!.location &&
        route.geometry!.last == route.destinationPlace!.location &&
        totalWalking == route.walkingDistance &&
        (totalFare - route.totalFare).abs() < 0.01 &&
        route.transfers == rideLegs.length - 1 &&
        route.estimatedMinutes == expectedMinutes &&
        rideLegs.every(
          (leg) =>
              leg.originPlace!.type == PlaceType.station ||
              leg.originPlace!.type == PlaceType.stop,
        ) &&
        rideLegs.every(
          (leg) =>
              leg.destinationPlace!.type == PlaceType.station ||
              leg.destinationPlace!.type == PlaceType.stop,
        ) &&
        rideLegs.every(
          (leg) =>
              _supportsMode(leg.originPlace!, leg.transportMode) &&
              _supportsMode(leg.destinationPlace!, leg.transportMode),
        );
  }

  static const _minimumAccessWalk = 100;
  static const _maximumAccessWalk = 400;

  bool _supportsMode(Place place, String mode) => switch (mode) {
    'LRT-1' => place.transportModes.contains('LRT-1'),
    'Jeepney' => place.transportModes.any(
      (value) =>
          value.toLowerCase().contains('jeep') &&
          !value.toLowerCase().contains('e-jeep'),
    ),
    'E-jeep' => place.transportModes.any(
      (value) => value.toLowerCase().contains('e-jeep'),
    ),
    'City bus (PUB)' => place.transportModes.any(
      (value) => value.toLowerCase().contains('bus'),
    ),
    _ => false,
  };

  int _rideMinutes(String mode, double distanceKm, int stops) {
    final rate = switch (mode) {
      'LRT-1' => 2.2,
      'Jeepney' => 5.4,
      'E-jeep' => 5.8,
      _ => 5.2,
    };
    final base = mode == 'LRT-1' ? 4 : 6;
    return (base + distanceKm * rate + stops * (mode == 'LRT-1' ? 1.4 : 0.5))
        .round()
        .clamp(2, 100)
        .toInt();
  }

  double _rideFare(String mode, double distanceKm, int stops) {
    final fare = switch (mode) {
      'LRT-1' => 15 + stops * 1.5,
      'Jeepney' => 13 + (distanceKm > 4 ? (distanceKm - 4) * 1.2 : 0),
      'E-jeep' => 15 + (distanceKm > 4 ? (distanceKm - 4) * 1.4 : 0),
      _ => 15 + (distanceKm > 4 ? (distanceKm - 4) * 1.5 : 0),
    };
    return fare.clamp(13, 40).toDouble();
  }

  String _rideDirection(String mode, Place origin, Place destination) {
    if (mode == 'LRT-1') {
      final direction = origin.location.latitude > destination.location.latitude
          ? 'southbound toward Baclaran'
          : 'northbound toward FPJ';
      return 'Ride LRT-1 $direction';
    }
    return 'Ride $mode toward ${destination.area}';
  }

  int _distanceMeters(LatLng first, LatLng second) =>
      const Distance().as(LengthUnit.Meter, first, second).round();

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
      final profile = switch (leg.transportMode) {
        'Walk' => OsrmProfile.walking,
        'Jeepney' || 'E-jeep' || 'City bus (PUB)' => OsrmProfile.driving,
        _ => null,
      };
      final path = leg.path;
      if (profile == null || path.length < 2) {
        legs.add(leg);
        continue;
      }
      try {
        final result = await _routeGeometryService.route(
          origin: path.first,
          destination: path.last,
          profile: profile,
        );
        legs.add(leg.copyWith(geometry: result.geometry));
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
    );
    _routes = [
      for (final candidate in _routes)
        if (candidate.id == route.id) updatedRoute else candidate,
    ];
    _selectedRoute = updatedRoute;
    _isRouteGeometryLoading = false;
    _routeGeometryNotice = hasFailure
        ? 'Some lines are approximate because OSRM routing is unavailable'
              '${failureMessage == null ? '.' : ': $failureMessage'}'
        : null;
    notifyListeners();
  }

  @override
  void dispose() {
    _routeGeometryRequestId++;
    super.dispose();
  }

  DateTime _departureTimeForChoice() {
    final now = DateTime.now();
    final match = RegExp(
      r'^(\d{1,2}):(\d{2})\s*(AM|PM)$',
      caseSensitive: false,
    ).firstMatch(_departureChoice.trim());
    if (match == null) return now;
    var hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    final isPm = match.group(3)!.toUpperCase() == 'PM';
    if (hour == 12) hour = 0;
    if (isPm) hour += 12;
    return DateTime(now.year, now.month, now.day, hour, minute);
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
    'Jeepney',
    'E-jeep',
    'City bus (PUB)',
  ];
  static const _streetWaypointIds = {
    'taft-avenue',
    'rizal-avenue',
    'pedro-gil-street',
    'recto-avenue',
    'lawton',
  };

  Future<void> setPassengerType(String value) async {
    _passengerType = value;
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_passengerKey, value);
  }

  Future<void> setPreferredTransport(String value) async {
    final modes = switch (value) {
      'LRT' => {'LRT-1'},
      'Jeep / E-jeep' => {'Jeepney', 'E-jeep'},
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
    _departureChoice = value;
    _updateRoutes();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_departureKey, value);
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
