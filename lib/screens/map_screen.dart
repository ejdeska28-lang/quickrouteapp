import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;

import '../core/app_config.dart';
import '../core/map_config.dart';
import '../core/trip_state.dart';
import '../data/mock_places.dart';
import '../data/place_repository.dart';
import '../services/current_location_service.dart';
import '../features/trip/trip_details_sheet.dart';
import '../widgets/carto_map_surface.dart';
import '../widgets/rail_station_map_marker.dart';
import 'prototype_screens.dart';
import 'transit_planner_screen.dart';

class QuickRouteMapScreen extends StatefulWidget {
  const QuickRouteMapScreen({
    super.key,
    this.locationService,
    this.showNavigationChrome = true,
    this.onPlanTrip,
    this.mapController,
    this.contentWidth,
    this.showHomeContent = true,
    this.leftPanelWidth = 0,
    this.rightPanelWidth = 400,
    this.bottomPanelFraction = 0,
    this.cameraFitEnabled = true,
    this.showMapControls = true,
    this.onMapReadyChanged,
    this.onCameraChanged,
    this.onChangeEndpoint,
    this.pinMode = false,
    this.placeRepository,
  });

  final CurrentLocationService? locationService;
  final bool showNavigationChrome;
  final VoidCallback? onPlanTrip;
  final MapController? mapController;
  final double? contentWidth;
  final bool showHomeContent;
  final double leftPanelWidth;
  final double rightPanelWidth;
  final double bottomPanelFraction;
  final bool cameraFitEnabled;
  final bool showMapControls;
  final ValueChanged<bool>? onMapReadyChanged;
  final ValueChanged<LatLng>? onCameraChanged;
  final ValueChanged<bool>? onChangeEndpoint;
  final bool pinMode;
  final PlaceRepository? placeRepository;

  @override
  State<QuickRouteMapScreen> createState() => _QuickRouteMapScreenState();
}

class _QuickRouteMapScreenState extends State<QuickRouteMapScreen> {
  late final MapController _mapController;
  late final MapOptions _mapOptions;

  bool _mapReady = false;
  bool _hasTileError = false;
  bool _isLocating = false;
  bool _showTripDetails = false;
  double _mapZoom = MapConfig.initialZoom;
  LatLng? _currentLocation;
  int _tileLayerRevision = 0;
  QuickRouteState? _observedTripState;
  String _lastRouteSignature = '';
  String _lastEndpointSignature = '';
  int _lastHomeRecenterVersion = -1;
  int? _lastSelectedLegIndex;
  int _lastNavigationStepIndex = 0;
  bool _lastHasActiveTrip = false;
  bool _lastIsNavigating = false;
  Size? _lastViewportSize;
  final FocusNode _mapFocusNode = FocusNode(debugLabel: 'QuickRoute map');

  CurrentLocationService get _locationService =>
      widget.locationService ?? const GeolocatorCurrentLocationService();

  @override
  void didUpdateWidget(covariant QuickRouteMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mapController != oldWidget.mapController) {
      throw StateError('The shell-owned map controller must remain stable.');
    }
    if (widget.cameraFitEnabled &&
        (!oldWidget.cameraFitEnabled ||
            widget.leftPanelWidth != oldWidget.leftPanelWidth ||
            widget.rightPanelWidth != oldWidget.rightPanelWidth ||
            widget.bottomPanelFraction != oldWidget.bottomPanelFraction)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedRoute());
    }
  }

  @override
  void initState() {
    super.initState();
    _mapController = widget.mapController ?? MapController();
    _mapOptions = MapOptions(
      initialCenter: MapConfig.eacManila,
      initialZoom: MapConfig.initialZoom,
      minZoom: MapConfig.minZoom,
      maxZoom: MapConfig.maxZoom,
      keepAlive: true,
      interactionOptions: const InteractionOptions(
        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
      ),
      cameraConstraint: CameraConstraint.containCenter(
        bounds: MapConfig.bounds,
      ),
      backgroundColor: const Color(0xFFE8EEEB),
      onMapReady: _onMapReady,
      onPositionChanged: _handleMapPositionChanged,
      onTap: (_, point) => _handleMapClick(point),
      onLongPress: (_, point) => _showPointActions(point),
    );
  }

  void _onMapReady() {
    if (!mounted || _mapReady) return;
    _mapZoom = _mapController.camera.zoom;
    setState(() => _mapReady = true);
    widget.onMapReadyChanged?.call(true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedRoute());
  }

  void _handleMapPositionChanged(MapCamera camera, bool _) {
    widget.onCameraChanged?.call(camera.center);
    final oldDetailLevel = _stationDetailLevel(_mapZoom);
    _mapZoom = camera.zoom;
    if (oldDetailLevel != _stationDetailLevel(_mapZoom) && mounted) {
      setState(() {});
    }
  }

  int _stationDetailLevel(double zoom) => zoom >= 15 ? 1 : 0;

  bool _isInManila(LatLng point) {
    final bounds = MapConfig.bounds;
    return point.latitude >= bounds.southWest.latitude &&
        point.latitude <= bounds.northEast.latitude &&
        point.longitude >= bounds.southWest.longitude &&
        point.longitude <= bounds.northEast.longitude;
  }

  Place _placeAtPoint(LatLng point) {
    final nearest = nearestMockPlace(point);
    final nearestMeters = const Distance().as(
      LengthUnit.Meter,
      point,
      nearest.location,
    );
    if (nearestMeters <= pinnedPlaceExactMatchMeters) return nearest;
    return Place(
      id: 'pin-${point.latitude.toStringAsFixed(5)}-${point.longitude.toStringAsFixed(5)}',
      name: pinnedPlaceName(point),
      area: 'Manila',
      type: PlaceType.area,
      location: point,
    );
  }

  Future<String?> _showMapActions(
    String title,
    List<(String, IconData)> actions,
  ) {
    if (MediaQuery.sizeOf(context).width < 600) {
      return showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        sheetAnimationStyle: _tripState.reduceMotion
            ? AnimationStyle.noAnimation
            : null,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              for (final (label, icon) in actions)
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.pop(context, label),
                ),
            ],
          ),
        ),
      );
    }
    return showDialog<String>(
      context: context,
      animationStyle: _tripState.reduceMotion
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, icon) in actions)
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(context, label),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showPointActions(LatLng point) async {
    if (!mounted || widget.pinMode) return;
    if (_selectAlternativeRouteAt(point)) return;
    if (!_isInManila(point)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('QuickRoute covers Manila only')),
      );
      return;
    }
    final place = _placeAtPoint(point);
    final choice = await _showMapActions(place.name, const [
      ('Directions from here', Icons.trip_origin),
      ('Directions to here', Icons.place_outlined),
      ('Save', Icons.bookmark_add_outlined),
    ]);
    if (!mounted || choice == null) return;
    if (choice == 'Directions from here') {
      _tripState.setOriginPlace(place);
      if (widget.showHomeContent) widget.onPlanTrip?.call();
    } else if (choice == 'Directions to here') {
      _tripState.setDestinationPlace(place);
      if (widget.showHomeContent) widget.onPlanTrip?.call();
    } else if (choice == 'Save') {
      await _tripState.toggleSavedPlace(place);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Saved'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _tripState.toggleSavedPlace(place),
          ),
        ),
      );
    }
  }

  void _handleMapClick(LatLng point) {
    if (!mounted || widget.pinMode) return;
    _selectAlternativeRouteAt(point);
  }

  Future<void> _showEndpointActions(bool isOrigin) async {
    final state = _tripState;
    final currentPlace = isOrigin ? state.originPlace : state.destinationPlace;
    if (currentPlace == null) return;
    final choice = await _showMapActions(
      isOrigin ? 'Starting point' : 'Destination',
      const [
        ('Change', Icons.edit_location_alt_outlined),
        ('Remove', Icons.delete_outline),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'Change') {
      widget.onChangeEndpoint?.call(isOrigin);
    } else if (choice == 'Remove') {
      if (isOrigin) {
        state.setOriginPlace(null);
      } else {
        state.setDestinationPlace(null);
      }
    }
  }

  QuickRouteState get _tripState => QuickRouteScope.of(context);

  List<TransportLeg> get _routeLegs => _tripState.selectedRoute.legs;

  List<LatLng> get _routePoints => _tripState.selectedRouteGeometry;

  List<LatLng> get _transitStopLocations => _routeLegs
      .where((leg) => leg.transportMode != 'Walk')
      .expand(
        (leg) => [leg.originPlace?.location, leg.destinationPlace?.location],
      )
      .whereType<LatLng>()
      .toSet()
      .toList();

  List<Polyline> get _routePolylines {
    final selectedLegIndex = _tripState.selectedLegIndex;
    final polylines = <Polyline>[];
    for (final route in _tripState.routes) {
      if (route.id == _tripState.selectedRoute.id ||
          route.geometry == null ||
          route.geometry!.length < 2 ||
          route.legs.any(
            (leg) =>
                leg.geometryIsApproximate && !leg.geometryIsRoutedApproximation,
          )) {
        continue;
      }
      polylines.add(
        Polyline(
          points: route.geometry!,
          strokeWidth: 4,
          color: const Color(0xFF7A1226).withValues(alpha: 0.22),
          pattern: StrokePattern.dashed(segments: [8, 6]),
        ),
      );
    }
    for (var index = 0; index < _routeLegs.length; index++) {
      final leg = _routeLegs[index];
      final points = leg.geometry;
      if (points == null ||
          points.length < 2 ||
          (leg.geometryIsApproximate && !leg.geometryIsRoutedApproximation)) {
        continue;
      }
      final isSelected = selectedLegIndex == null || selectedLegIndex == index;
      final routePattern = isSelected || !_tripState.colourBlindSafeRoutes
          ? const StrokePattern.solid()
          : leg.transportMode == 'LRT-1'
          ? StrokePattern.dashed(segments: [12, 5])
          : const StrokePattern.dotted();
      if (leg.transportMode == 'Walk') {
        polylines.add(
          Polyline(
            points: points,
            strokeWidth: isSelected ? 4 : 3,
            color: const Color(0xFF963F4C)
                .withValues(alpha: isSelected ? 0.9 : 0.3),
            pattern: isSelected
                ? const StrokePattern.solid()
                : const StrokePattern.dotted(),
          ),
        );
      } else {
        polylines
          ..add(
            Polyline(
              points: points,
              strokeWidth: isSelected ? 10 : 8,
              color: Colors.white.withValues(alpha: isSelected ? 1 : 0.45),
              pattern: routePattern,
            ),
          )
          ..add(
            Polyline(
              points: points,
              strokeWidth: isSelected ? 6 : 4,
              color: const Color(0xFF7A1226)
                  .withValues(alpha: isSelected ? 1 : 0.35),
              pattern: routePattern,
            ),
          );
      }
    }
    return polylines;
  }

  bool _selectAlternativeRouteAt(LatLng point) {
    DemoRoute? nearestRoute;
    var nearestDistance = 70.0;
    for (final route in _tripState.routes) {
      if (route.id == _tripState.selectedRoute.id) continue;
      if (route.legs.any(
        (leg) =>
            leg.geometryIsApproximate && !leg.geometryIsRoutedApproximation,
      )) {
        continue;
      }
      final geometry = route.geometry;
      if (geometry == null || geometry.length < 2) continue;
      for (var index = 0; index < geometry.length - 1; index++) {
        final distance = _distanceToSegmentMeters(
          point,
          geometry[index],
          geometry[index + 1],
        );
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearestRoute = route;
        }
      }
    }
    if (nearestRoute == null) return false;
    _tripState.selectRoute(nearestRoute);
    return true;
  }

  double _distanceToSegmentMeters(LatLng point, LatLng start, LatLng end) {
    final latitudeScale = 111132.0;
    final longitudeScale = 111320 * math.cos(point.latitude * math.pi / 180);
    final startX = (start.longitude - point.longitude) * longitudeScale;
    final startY = (start.latitude - point.latitude) * latitudeScale;
    final endX = (end.longitude - point.longitude) * longitudeScale;
    final endY = (end.latitude - point.latitude) * latitudeScale;
    final segmentX = endX - startX;
    final segmentY = endY - startY;
    final lengthSquared = segmentX * segmentX + segmentY * segmentY;
    final progress = lengthSquared == 0
        ? 0.0
        : (-(startX * segmentX + startY * segmentY) / lengthSquared).clamp(
            0.0,
            1.0,
          );
    final closestX = startX + segmentX * progress;
    final closestY = startY + segmentY * progress;
    return math.sqrt(closestX * closestX + closestY * closestY);
  }

  LatLng get _pinA =>
      QuickRouteScope.of(context).originPlace?.location ??
      const LatLng(14.609, 120.99);

  LatLng get _pinB =>
      QuickRouteScope.of(context).destinationPlace?.location ??
      const LatLng(14.609, 120.99);

  List<ml.LineOptions> get _cartoLines {
    final selectedLegIndex = _tripState.selectedLegIndex;
    return [
      for (var index = 0; index < _routeLegs.length; index++)
        if (_routeLegs[index].transportMode != 'Walk' &&
            (!_routeLegs[index].geometryIsApproximate ||
                _routeLegs[index].geometryIsRoutedApproximation) &&
            _routeLegs[index].geometry != null &&
            _routeLegs[index].geometry!.length > 1) ...[
          mapLine(
            points: _routeLegs[index].geometry!,
            color: '#FFFFFF',
            width: selectedLegIndex == null || selectedLegIndex == index
                ? 10
                : 8,
            opacity: selectedLegIndex == null || selectedLegIndex == index
                ? 1
                : 0.3,
          ),
          mapLine(
            points: _routeLegs[index].geometry!,
            color: '#7A1226',
            width: selectedLegIndex == null || selectedLegIndex == index
                ? 6
                : 4,
            opacity: selectedLegIndex == null || selectedLegIndex == index
                ? 1
                : 0.3,
          ),
        ],
    ];
  }

  List<List<LatLng>> get _cartoWalkingLines => [
    for (final leg in _routeLegs)
      if (leg.transportMode == 'Walk' &&
          !leg.geometryIsApproximate &&
          leg.geometry != null &&
          leg.geometry!.length > 1)
        leg.geometry!,
  ];

  List<List<LatLng>> get _cartoHighlightedWalkingLines {
    final selectedLegIndex = _tripState.selectedLegIndex;
    if (selectedLegIndex == null ||
        selectedLegIndex < 0 ||
        selectedLegIndex >= _routeLegs.length) {
      return const [];
    }
    final leg = _routeLegs[selectedLegIndex];
    return leg.transportMode == 'Walk' &&
            !leg.geometryIsApproximate &&
            leg.geometry != null
        ? [leg.geometry!]
        : const [];
  }

  List<ml.CircleOptions> get _cartoCircles => [
    for (final point in _transitStopLocations)
      mapCircle(
        point: point,
        radius: 5,
        color: '#FFFFFF',
        strokeColor: '#7A1226',
        strokeWidth: 2,
      ),
    for (final place
        in _routeLegs.expand((leg) => leg.intermediateStops).toSet())
      mapCircle(
        point: place.location,
        radius: 5,
        color: '#FFFFFF',
        strokeColor: '#7A1226',
        strokeWidth: 2,
      ),
    if (_tripState.hasPlannedTrip)
      mapCircle(
        point: _pinA,
        radius: 9,
        color: '#FFFFFF',
        strokeColor: _tripState.highContrast ? '#FFFFFF' : '#7A1226',
        strokeWidth: _tripState.highContrast ? 4 : 3,
      ),
    if (_tripState.previewPlace case final preview?)
      mapCircle(
        point: preview.location,
        radius: 11,
        color: '#FFFFFF',
        strokeColor: '#B32635',
        strokeWidth: 4,
      ),
    if (_tripState.hasPlannedTrip)
      mapCircle(
        point: _pinB,
        radius: 9,
        color: '#7B1226',
        strokeColor: _tripState.highContrast ? '#FFFFFF' : '#7A1226',
        strokeWidth: _tripState.highContrast ? 4 : 3,
      ),
    if (_currentLocation case final currentLocation?)
      mapCircle(
        point: currentLocation,
        radius: 7,
        color: '#A83A4A',
        strokeColor: '#FFFFFF',
        strokeWidth: 3,
      ),
  ];

  List<ml.SymbolOptions> get _cartoSymbols =>
      QuickRouteScope.of(context).simpleMap ||
          !QuickRouteScope.of(context).hasPlannedTrip
      ? const []
      : [mapLabel(point: _pinA, text: 'A'), mapLabel(point: _pinB, text: 'B')];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewportSize = MediaQuery.sizeOf(context);
    final viewportChanged =
        _lastViewportSize != null && _lastViewportSize != viewportSize;
    _lastViewportSize = viewportSize;
    final state = QuickRouteScope.of(context);
    if (!identical(_observedTripState, state)) {
      _observedTripState?.removeListener(_onTripStateChanged);
      _observedTripState = state..addListener(_onTripStateChanged);
      _lastRouteSignature = _signatureFor(state);
      _lastEndpointSignature = _endpointSignatureFor(state);
      _lastHomeRecenterVersion = state.homeRecenterVersion;
      _lastSelectedLegIndex = state.selectedLegIndex;
      _lastNavigationStepIndex = state.navigationStepIndex;
      _lastHasActiveTrip = state.hasActiveTrip;
      _lastIsNavigating = state.isNavigating;
      _showTripDetails = state.hasActiveTrip;
    }
    if (viewportChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedRoute());
    }
  }

  String _signatureFor(QuickRouteState state) => state.selectedRouteGeometry
      .map((point) => '${point.latitude},${point.longitude}')
      .join('|');

  String _endpointSignatureFor(QuickRouteState state) =>
      '${state.originPlace?.location}|${state.destinationPlace?.location}';

  void _onTripStateChanged() {
    final state = _observedTripState;
    if (!mounted || state == null) return;
    final signature = _signatureFor(state);
    final endpointSignature = _endpointSignatureFor(state);
    final endpointsChanged = endpointSignature != _lastEndpointSignature;
    final didRecenter = state.homeRecenterVersion != _lastHomeRecenterVersion;
    final tripAvailabilityChanged = state.hasActiveTrip != _lastHasActiveTrip;
    final routeChanged = signature != _lastRouteSignature;
    final selectionChanged = state.selectedLegIndex != _lastSelectedLegIndex;
    final navigationChanged =
        state.navigationStepIndex != _lastNavigationStepIndex ||
        state.isNavigating != _lastIsNavigating;
    if (!didRecenter &&
        !routeChanged &&
        !endpointsChanged &&
        !selectionChanged &&
        !navigationChanged &&
        !tripAvailabilityChanged) {
      return;
    }
    setState(() {
      if (tripAvailabilityChanged) {
        _showTripDetails = state.hasActiveTrip;
      }
      _lastRouteSignature = signature;
      _lastEndpointSignature = endpointSignature;
      _lastHomeRecenterVersion = state.homeRecenterVersion;
      _lastSelectedLegIndex = state.selectedLegIndex;
      _lastNavigationStepIndex = state.navigationStepIndex;
      _lastHasActiveTrip = state.hasActiveTrip;
      _lastIsNavigating = state.isNavigating;
    });
    if (didRecenter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_mapReady) return;
        _mapController.move(const LatLng(14.609, 120.99), 14);
      });
      return;
    }
    if (routeChanged || endpointsChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitSelectedRoute());
    }
  }

  void _fitSelectedRoute() {
    if (!mounted || !_mapReady || !widget.cameraFitEnabled) return;
    final state = _tripState;
    final points = state.hasActiveTrip
        ? <LatLng>[
            ..._routePoints,
            state.originPlace!.location,
            state.destinationPlace!.location,
          ]
        : state.hasPlannedTrip
        ? [state.originPlace!.location, state.destinationPlace!.location]
        : const <LatLng>[];
    if (points.length < 2) return;
    final size = MediaQuery.sizeOf(context);
    final layoutWidth = widget.contentWidth ?? size.width;
    final isPhone = layoutWidth < 700;
    final panelAwarePadding = EdgeInsets.only(
      left: widget.leftPanelWidth + 20,
      top: widget.showHomeContent ? 84 : 88,
      right: widget.rightPanelWidth + 20,
      bottom: widget.bottomPanelFraction > 0
          ? size.height * widget.bottomPanelFraction
          : isPhone && _showTripDetails
          ? size.height * 0.46
          : 32,
    );
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: panelAwarePadding,
        maxZoom: MapConfig.maxZoom,
      ),
    );
  }

  Marker _stationMarker(LatLng point, String? label) => Marker(
    point: point,
    width: label == null ? 16 : 140,
    height: 28,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showPointActions(point),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF7A1226), width: 3),
              ),
            ),
            if (label != null) ...[
              const SizedBox(width: 4),
              Flexible(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 1,
                    ),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF351316),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Marker _endpointMarker({
    required LatLng point,
    required String label,
    bool highContrast = false,
  }) => Marker(
    point: point,
    width: 44,
    height: 44,
    alignment: Alignment.topCenter,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Semantics(
        button: true,
        label: label == 'A'
            ? 'Starting point. Change or remove.'
            : 'Destination. Change or remove.',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _showEndpointActions(label == 'A'),
          child: _PlainMapPin(highContrast: highContrast, label: label),
        ),
      ),
    ),
  );

  KeyEventResult _handleMapKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !_mapReady) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd) {
      _zoomBy(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _zoomBy(-1);
      return KeyEventResult.handled;
    }
    final camera = _mapController.camera;
    final degreesPerPixel = 360 / (256 * math.pow(2, camera.zoom).toDouble());
    final step = degreesPerPixel * 80;
    var latitude = camera.center.latitude;
    var longitude = camera.center.longitude;
    if (key == LogicalKeyboardKey.arrowLeft) {
      longitude -= step;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      longitude += step;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      latitude += step;
    } else if (key == LogicalKeyboardKey.arrowDown) {
      latitude -= step;
    } else {
      return KeyEventResult.ignored;
    }
    final bounds = MapConfig.bounds;
    _mapController.move(
      LatLng(
        latitude.clamp(bounds.southWest.latitude, bounds.northEast.latitude),
        longitude.clamp(bounds.southWest.longitude, bounds.northEast.longitude),
      ),
      camera.zoom,
    );
    return KeyEventResult.handled;
  }

  void _onTileError(Object error) {
    if (!mounted || _hasTileError) return;
    debugPrint('QuickRoute map tile request failed: $error');
    setState(() => _hasTileError = true);
  }

  void _retryTiles() {
    setState(() {
      _hasTileError = false;
      _tileLayerRevision++;
    });
  }

  void _zoomBy(double amount) {
    if (!_mapReady) return;
    final camera = _mapController.camera;
    final zoom = (camera.zoom + amount)
        .clamp(MapConfig.minZoom, MapConfig.maxZoom)
        .toDouble();
    _mapController.move(camera.center, zoom);
  }

  Future<void> _findCurrentLocation() async {
    if (_isLocating || !_mapReady) return;
    setState(() => _isLocating = true);

    try {
      final location = await _locationService.getCurrentLocation();
      if (!mounted) return;
      if (_currentLocation != location) {
        setState(() => _currentLocation = location);
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      final camera = _mapController.camera;
      if (const Distance().as(LengthUnit.Meter, camera.center, location) > 5) {
        _mapController.move(location, camera.zoom);
      }
    } on CurrentLocationFailure catch (failure) {
      if (mounted) _showLocationFailure(failure.reason);
    } on PlatformException catch (error) {
      debugPrint('QuickRoute location request failed: $error');
      if (mounted) _showLocationFailure(LocationFailureReason.unavailable);
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _showLocationFailure(LocationFailureReason reason) {
    final settingsAction = switch (reason) {
      LocationFailureReason.permissionDeniedForever => SnackBarAction(
        label: 'App settings',
        onPressed: () =>
            unawaited(_openSettings(_locationService.openAppSettings)),
      ),
      LocationFailureReason.serviceDisabled => SnackBarAction(
        label: 'Location settings',
        onPressed: () =>
            unawaited(_openSettings(_locationService.openLocationSettings)),
      ),
      _ => null,
    };

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_messageFor(reason)),
        action: settingsAction,
        duration: const Duration(seconds: 6),
      ),
    );
  }

  String _messageFor(LocationFailureReason reason) => switch (reason) {
    LocationFailureReason.serviceDisabled =>
      'Location services are off. Turn them on and try again.',
    LocationFailureReason.permissionDenied =>
      'Location permission was denied. Allow access and try again.',
    LocationFailureReason.permissionDeniedForever => 'Location permission is disabled for QuickRoute. Enable it in app settings.',
    LocationFailureReason.permissionRequestInProgress =>
      'A location permission request is already in progress.',
    LocationFailureReason.permissionConfiguration =>
      'Location access is not configured for this app.',
    LocationFailureReason.timeout =>
      'Could not get your location in time. Try again in a moment.',
    LocationFailureReason.unavailable =>
      'Your location is unavailable right now. Please try again.',
  };

  void _startNavigation() {
    _tripState.startNavigation();
  }

  Widget _buildNavigationBanner(QuickRouteState state) {
    final route = state.selectedRoute;
    if (!state.isNavigating || route.legs.isEmpty) {
      return const SizedBox.shrink();
    }
    final step =
        route.legs[state.navigationStepIndex
            .clamp(0, route.legs.length - 1)
            .toInt()];
    final title = step.transportMode == 'Walk'
        ? 'Walk to ${step.destination}'
        : 'Take ${step.transportMode} from ${step.origin}';
    final detail = step.transportMode == 'Walk'
        ? '${step.walkingDistance ?? 0} m${step.durationAvailable ? ' · ${step.estimatedMinutes} min' : ''}'
        : '${step.direction} · ${step.stops ?? 1} stops';
    return Material(
      color: const Color(0xFF701C2B),
      elevation: 5,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.navigation, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Navigation preview',
                    style: TextStyle(
                      color: Color(0xFFF8E9EB),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFF8E9EB),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openSettings(Future<bool> Function() openSettings) async {
    try {
      final didOpen = await openSettings();
      if (!didOpen && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open device settings.')),
        );
      }
    } on PlatformException catch (error) {
      debugPrint('Could not open location settings: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open device settings.')),
        );
      }
    }
  }

  Widget _buildTile(
    BuildContext context,
    Widget tileWidget,
    TileImage tile, {
    required bool highContrast,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return AnimatedBuilder(
      animation: tile,
      child: tileWidget,
      builder: (context, child) {
        if (tile.loadFinishedAt == null) {
          return ColoredBox(
            color: colorScheme.surfaceContainerHighest,
            child: const Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }

        if (tile.loadError) {
          return ColoredBox(
            color: colorScheme.errorContainer,
            child: Center(
              child: Icon(
                Icons.broken_image_outlined,
                color: colorScheme.onErrorContainer,
              ),
            ),
          );
        }

        return highContrast
            ? ColorFiltered(
                colorFilter: const ColorFilter.matrix([
                  0.78,
                  0,
                  0,
                  0,
                  -8,
                  0,
                  0.78,
                  0,
                  0,
                  -8,
                  0,
                  0,
                  0.78,
                  0,
                  -8,
                  0,
                  0,
                  0,
                  1,
                  0,
                ]),
                child: child!,
              )
            : child!;
      },
    );
  }

  Widget _buildCartoMap(String styleUrl) => CartoMapSurface(
    key: ValueKey(_tileLayerRevision),
    styleUrl: styleUrl,
    center: MapConfig.manila,
    zoom: MapConfig.initialZoom,
    minZoom: MapConfig.minZoom,
    maxZoom: MapConfig.maxZoom,
    southWest: MapConfig.bounds.southWest,
    northEast: MapConfig.bounds.northEast,
    mapController: _mapController,
    lines: _cartoLines,
    circles: widget.pinMode ? const [] : _cartoCircles,
    symbols: widget.pinMode ? const [] : _cartoSymbols,
    walkingLines: _cartoWalkingLines,
    highlightedWalkingLines: _cartoHighlightedWalkingLines,
    onMapReady: _onMapReady,
    onMapClick: _handleMapClick,
    onMapLongPress: _showPointActions,
    onMarkerTap: widget.pinMode
        ? null
        : (point) {
            final distanceToOrigin = const Distance().as(
              LengthUnit.Meter,
              point,
              _pinA,
            );
            final distanceToDestination = const Distance().as(
              LengthUnit.Meter,
              point,
              _pinB,
            );
            if (_tripState.hasPlannedTrip && distanceToOrigin <= 20) {
              _showEndpointActions(true);
            } else if (_tripState.hasPlannedTrip &&
                distanceToDestination <= 20) {
              _showEndpointActions(false);
            } else {
              _showPointActions(point);
            }
          },
    onLoadTimeout: () =>
        _onTileError(StateError('CARTO style did not load in time')),
  );

  Widget _buildRasterMap(BuildContext context) => Listener(
    onPointerDown: (_) => _mapFocusNode.requestFocus(),
    child: Focus(
      focusNode: _mapFocusNode,
      onKeyEvent: _handleMapKey,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: FlutterMap(
          mapController: _mapController,
          options: _mapOptions,
          children: [
            TileLayer(
              key: ValueKey(_tileLayerRevision),
              urlTemplate: MapConfig.tileUrlTemplate,
              subdomains: MapConfig.tileSubdomains,
              userAgentPackageName: MapConfig.userAgentPackageName,
              maxNativeZoom: MapConfig.maxNativeZoom,
              tileBounds: MapConfig.bounds,
              tileBuilder: (context, tileWidget, tile) => _buildTile(
                context,
                tileWidget,
                tile,
                highContrast: _tripState.highContrast,
              ),
              errorTileCallback: (_, error, _) => _onTileError(error),
            ),
            PolylineLayer(polylines: _routePolylines),
            MarkerLayer(
              markers: widget.pinMode
                  ? const []
                  : [
                      for (final point in _transitStopLocations)
                        _stationMarker(point, null),
                      if (!QuickRouteScope.of(context).simpleMap &&
                          _mapZoom >= 15)
                        for (final station in QuickRouteScope.of(
                          context,
                        ).railStations)
                          Marker(
                            point: station.location,
                            width: 20,
                            height: 20,
                            child: RailStationMapMarker(
                              key: ValueKey('rail-station-${station.id}'),
                              name: station.name,
                            ),
                          ),
                      for (final place
                          in _routeLegs
                              .expand((leg) => leg.intermediateStops)
                              .toSet())
                        _stationMarker(place.location, null),
                      if (QuickRouteScope.of(context).hasPlannedTrip)
                        _endpointMarker(
                          point: _pinA,
                          label: 'A',
                          highContrast: _tripState.highContrast,
                        ),
                      if (QuickRouteScope.of(context).hasPlannedTrip)
                        _endpointMarker(
                          point: _pinB,
                          label: 'B',
                          highContrast: _tripState.highContrast,
                        ),
                      if (_currentLocation case final currentLocation?)
                        Marker(
                          point: currentLocation,
                          width: 36,
                          height: 36,
                          child: Semantics(
                            label: 'Your current location',
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.secondary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Theme.of(context).colorScheme.surface,
                                  width: 4,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.22),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      if (QuickRouteScope.of(context).previewPlace
                          case final preview?)
                        Marker(
                          point: preview.location,
                          width: 40,
                          height: 40,
                          child: Semantics(
                            label: 'Preview location: ${preview.name}',
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: const Color(0xFFB32635),
                                  width: 4,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black26,
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
            ),
          ],
        ),
      ),
    ),
  );

  @override
  void dispose() {
    _observedTripState?.removeListener(_onTripStateChanged);
    _mapFocusNode.dispose();
    if (widget.mapController == null) _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final state = QuickRouteScope.of(context);
    final layoutWidth = widget.contentWidth ?? MediaQuery.sizeOf(context).width;
    final tripDetailsCoverControls =
        !widget.pinMode &&
        state.hasActiveTrip &&
        _showTripDetails &&
        layoutWidth < 1200;
    final controlsRight =
        !widget.pinMode &&
            state.hasActiveTrip &&
            _showTripDetails &&
            layoutWidth >= 1200
        ? widget.rightPanelWidth + 16
        : 16.0;

    return Scaffold(
      appBar: widget.showHomeContent
          ? AppBar(
              title: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('QuickRoute'),
                  Text(
                    'EAC Manila',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Plan a trip',
                  onPressed:
                      widget.onPlanTrip ??
                      () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => TransitPlannerScreen(
                            repository: widget.placeRepository,
                          ),
                        ),
                      ),
                  icon: const Icon(Icons.alt_route),
                ),
              ],
            )
          : null,
      body: Stack(
        children: [
          if (widget.showNavigationChrome &&
              MediaQuery.sizeOf(context).width >= 1024)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 88,
              child: NavigationRail(
                backgroundColor: const Color(0xFFFFF9F0),
                selectedIndex: 0,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: (index) {
                  if (index == 1) {
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => TransitPlannerScreen(
                          repository: widget.placeRepository,
                        ),
                      ),
                    );
                  } else if (index == 2) {
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const AccountScreen(),
                      ),
                    );
                  } else if (index == 3) {
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const SettingsScreen(),
                      ),
                    );
                  }
                },
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: Text('Home'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.search_outlined),
                    selectedIcon: Icon(Icons.search),
                    label: Text('Search'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.person_outline),
                    selectedIcon: Icon(Icons.person),
                    label: Text('Account'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('Settings'),
                  ),
                ],
              ),
            ),
          if (MapConfig.cartoStyleUrl case final styleUrl?)
            _buildCartoMap(styleUrl)
          else
            _buildRasterMap(context),
          Positioned(
            left: 8,
            bottom: 8,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  MapConfig.attribution,
                  style: TextStyle(fontSize: 10),
                ),
              ),
            ),
          ),
          if (!state.simpleMap &&
              _mapZoom >= 15 &&
              state.railStations.isNotEmpty)
            const Positioned(
              left: 8,
              bottom: 40,
              child: RailStationMapLegend(),
            ),
          if (widget.showHomeContent)
            Positioned(
              top: 16,
              left: 16,
              right: 76,
              child: Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Material(
                    color: const Color(0xFFFFF9F0),
                    elevation: 5,
                    shadowColor: Colors.black26,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap:
                          widget.onPlanTrip ??
                          () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => TransitPlannerScreen(
                                repository: widget.placeRepository,
                              ),
                            ),
                          ),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.search, color: Color(0xFF7A1F35)),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Where to?',
                                style: TextStyle(
                                  color: Color(0xFF887775),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(Icons.tune_rounded, color: Color(0xFF7A1F35)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!widget.pinMode && state.isNavigating)
            Positioned(
              top: 82,
              left: 16,
              right: MediaQuery.sizeOf(context).width < 600
                  ? 16
                  : widget.rightPanelWidth + 16,
              child: _buildNavigationBanner(state),
            ),
          if (widget.showHomeContent) ...[
            Positioned(
              top: 82,
              left: 16,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.home_outlined, size: 18),
                      label: const Text('Saved home'),
                      onPressed: () => QuickRouteScope.of(context)
                          .setOriginPlace(
                            mockPlaces.firstWhere(
                              (place) => place.id == 'sampaloc',
                            ),
                          ),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.school_outlined, size: 18),
                      label: const Text('School'),
                      onPressed: () => QuickRouteScope.of(context)
                          .setDestinationPlace(
                            mockPlaces.firstWhere((place) => place.id == 'eac'),
                          ),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.history, size: 18),
                      label: const Text('Recent'),
                      onPressed: widget.onPlanTrip,
                    ),
                  ],
                ),
              ),
            ),
            Builder(
              builder: (context) {
                final width =
                    widget.contentWidth ?? MediaQuery.sizeOf(context).width;
                if (widget.pinMode || !state.hasActiveTrip) {
                  return const SizedBox.shrink();
                }
                if (width < 700) {
                  if (!_showTripDetails) {
                    return Positioned(
                      right: 16,
                      bottom: 106,
                      child: FloatingActionButton.extended(
                        onPressed: () =>
                            setState(() => _showTripDetails = true),
                        icon: const Icon(Icons.route),
                        label: const Text('Trip details'),
                      ),
                    );
                  }
                  return Positioned.fill(
                    child: TripDetailsSheet(
                      onClose: () => setState(() => _showTripDetails = false),
                      onEditLocation:
                          widget.onPlanTrip ??
                          () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => TransitPlannerScreen(
                                repository: widget.placeRepository,
                              ),
                            ),
                          ),
                      onTryNearbyStops: () =>
                          widget.onChangeEndpoint?.call(true),
                      onWalkPartway: () => widget.onChangeEndpoint?.call(false),
                      onStartNavigation: _startNavigation,
                    ),
                  );
                }
                if (width < 1200) {
                  return Positioned.fill(
                    child: TripDetailsSheet(
                      docked: false,
                      onEditLocation:
                          widget.onPlanTrip ??
                          () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => TransitPlannerScreen(
                                repository: widget.placeRepository,
                              ),
                            ),
                          ),
                      onTryNearbyStops: () =>
                          widget.onChangeEndpoint?.call(true),
                      onWalkPartway: () => widget.onChangeEndpoint?.call(false),
                      onStartNavigation: _startNavigation,
                    ),
                  );
                }
                const panelWidth = 400.0;
                return Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: panelWidth,
                  child: TripDetailsSheet(
                    onEditLocation:
                        widget.onPlanTrip ??
                        () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TransitPlannerScreen(
                              repository: widget.placeRepository,
                            ),
                          ),
                        ),
                    onTryNearbyStops: () => widget.onChangeEndpoint?.call(true),
                    onWalkPartway: () => widget.onChangeEndpoint?.call(false),
                    onStartNavigation: _startNavigation,
                  ),
                );
              },
            ),
          ],
          if (widget.showMapControls && !tripDetailsCoverControls) ...[
            Positioned(
              top: 76,
              right: controlsRight,
              child: Material(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                elevation: 3,
                child: Column(
                  children: [
                    IconButton(
                      tooltip: 'Zoom in',
                      onPressed: _mapReady ? () => _zoomBy(1) : null,
                      icon: const Icon(Icons.add),
                    ),
                    const Divider(height: 1, indent: 8, endIndent: 8),
                    IconButton(
                      tooltip: 'Zoom out',
                      onPressed: _mapReady ? () => _zoomBy(-1) : null,
                      icon: const Icon(Icons.remove),
                    ),
                    const Divider(height: 1, indent: 8, endIndent: 8),
                    IconButton(
                      tooltip: 'Fit route',
                      onPressed: _mapReady && state.hasPlannedTrip
                          ? _fitSelectedRoute
                          : null,
                      icon: const Icon(Icons.fit_screen),
                    ),
                    const Divider(height: 1, indent: 8, endIndent: 8),
                    IconButton(
                      tooltip: 'Find my location',
                      onPressed: _mapReady && !_isLocating
                          ? _findCurrentLocation
                          : null,
                      icon: _isLocating
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_hasTileError)
            Positioned(
              top: 16,
              left: 16,
              right: 80,
              child: Semantics(
                liveRegion: true,
                child: Material(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12, right: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.wifi_off,
                          color: colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            MapConfig.cartoStyleUrl == null
                                ? 'Map tiles failed to load.'
                                : 'Map style failed to load.',
                          ),
                        ),
                        TextButton(
                          onPressed: _retryTiles,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar:
          !widget.showNavigationChrome ||
              MediaQuery.sizeOf(context).width >= 1024
          ? null
          : NavigationBar(
              selectedIndex: 0,
              onDestinationSelected: (index) {
                if (index == 0) return;
                if (index == 1) {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => TransitPlannerScreen(
                        repository: widget.placeRepository,
                      ),
                    ),
                  );
                } else if (index == 2) {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const AccountScreen(),
                    ),
                  );
                } else if (index == 3) {
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  );
                }
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                NavigationDestination(
                  icon: Icon(Icons.search_outlined),
                  selectedIcon: Icon(Icons.search),
                  label: 'Search',
                ),
                NavigationDestination(
                  icon: Icon(Icons.person_outline),
                  selectedIcon: Icon(Icons.person),
                  label: 'Account',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            ),
    );
  }
}

class _PlainMapPin extends StatelessWidget {
  const _PlainMapPin({this.highContrast = false, this.label});

  final bool highContrast;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final pinColor = label == 'A'
        ? const Color(0xFF00695C)
        : const Color(0xFFB54708);
    return Container(
      key: label == null ? null : ValueKey('map-screen-endpoint-pin-$label'),
      decoration: BoxDecoration(
        color: label == null ? Colors.white : pinColor,
        shape: BoxShape.circle,
        border: Border.all(
          color: highContrast ? Colors.black : Colors.white,
          width: highContrast ? 4 : 3,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      alignment: Alignment.bottomCenter,
      child: label == null
          ? const Padding(
              padding: EdgeInsets.only(bottom: 7),
              child: Icon(
                Icons.location_on,
                color: Color(0xFF7B1226),
                size: 24,
              ),
            )
          : Text(
              label!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
    );
  }
}
