import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/map_config.dart';
import '../core/trip_state.dart';
import 'carto_map_surface.dart';
import 'rail_station_map_marker.dart';

class RouteMapPanel extends StatefulWidget {
  const RouteMapPanel({
    super.key,
    this.origin,
    this.destination,
    this.routePoints,
    this.legs,
    this.selectedLegIndex,
    this.initialCenter,
    this.initialZoom,
    this.mapController,
    this.onTap,
    this.onCameraChanged,
    this.onMapReady,
  });

  final LatLng? origin;
  final LatLng? destination;
  final List<LatLng>? routePoints;
  final List<TransportLeg>? legs;
  final int? selectedLegIndex;
  final LatLng? initialCenter;
  final double? initialZoom;
  final MapController? mapController;
  final ValueChanged<LatLng>? onTap;
  final ValueChanged<LatLng>? onCameraChanged;
  final VoidCallback? onMapReady;

  @override
  State<RouteMapPanel> createState() => _RouteMapPanelState();
}

class _RouteMapPanelState extends State<RouteMapPanel> {
  bool _mapReady = false;
  double _mapZoom = MapConfig.initialZoom;
  final ValueNotifier<int> _cameraRevision = ValueNotifier(0);

  LatLng? get origin => widget.origin;
  LatLng? get destination => widget.destination;
  List<LatLng>? get routePoints => widget.routePoints;
  List<TransportLeg>? get legs => widget.legs;
  int? get selectedLegIndex => widget.selectedLegIndex;
  LatLng? get initialCenter => widget.initialCenter;
  double? get initialZoom => widget.initialZoom;
  MapController? get mapController => widget.mapController;
  ValueChanged<LatLng>? get onTap => widget.onTap;
  ValueChanged<LatLng>? get onCameraChanged => widget.onCameraChanged;
  VoidCallback? get onMapReady => widget.onMapReady;

  @override
  void initState() {
    super.initState();
    _mapZoom = initialZoom ?? MapConfig.initialZoom;
  }

  @override
  void didUpdateWidget(covariant RouteMapPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialZoom != widget.initialZoom) {
      _mapZoom = initialZoom ?? MapConfig.initialZoom;
    }
    final pathChanged =
        _pathSignature(oldWidget.routePoints, oldWidget.legs) !=
        _pathSignature(widget.routePoints, widget.legs);
    final segmentChanged =
        oldWidget.selectedLegIndex != widget.selectedLegIndex;
    if (pathChanged || segmentChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fitSelectedGeometry(segmentChanged: segmentChanged);
      });
    }
  }

  @override
  void dispose() {
    _cameraRevision.dispose();
    super.dispose();
  }

  void _handleMapReady() {
    if (!mounted) return;
    _mapReady = true;
    _cameraRevision.value++;
    onMapReady?.call();
  }

  void _handleCameraChanged(LatLng center, double zoom) {
    if (!mounted) return;
    onCameraChanged?.call(center);
    final detailLevelChanged = (_mapZoom >= 15) != (zoom >= 15);
    _mapZoom = zoom;
    if (detailLevelChanged) setState(() {});
    _cameraRevision.value++;
  }

  EdgeInsets _routeFitPadding(Size size) {
    final hasRail = size.width >= 781;
    final contentWidth = size.width - (hasRail ? 81 : 0);
    if (contentWidth >= 1200) {
      return const EdgeInsets.only(left: 496, top: 96, right: 204, bottom: 28);
    }
    if (contentWidth >= 700) {
      return EdgeInsets.only(
        left: 356,
        top: 184,
        right: 24,
        bottom: size.height * 0.60,
      );
    }
    return EdgeInsets.only(
      left: 20,
      top: 240,
      right: 20,
      bottom: size.height * 0.48,
    );
  }

  Widget _cartoMarkerOverlay(
    QuickRouteState? tripState,
    List<MapEntry<int, TransportLeg>>? ridingLegs,
  ) {
    final controller = mapController;
    if (!_mapReady || controller == null) return const SizedBox.expand();
    return ValueListenableBuilder<int>(
      valueListenable: _cameraRevision,
      builder: (context, _, _) => LayoutBuilder(
        builder: (context, constraints) {
          final camera = controller.camera;
          final markers = <Widget>[];

          void addPlaceLabel(LatLng point, String marker, String name) {
            final screenPoint = camera.latLngToScreenOffset(point);
            final labelWidth = 176.0;
            final minLeft = constraints.maxWidth >= 1200 ? 400.0 : 0.0;
            final maxLeft = (constraints.maxWidth - labelWidth)
                .clamp(minLeft, double.infinity)
                .toDouble();
            var left = marker == 'A'
                ? screenPoint.dx + 12
                : screenPoint.dx - labelWidth - 12;
            if (marker == 'B' && left < minLeft) {
              left = screenPoint.dx + 12;
            } else if (marker == 'A' && left > maxLeft) {
              left = screenPoint.dx - labelWidth - 12;
            }
            left = left.clamp(minLeft, maxLeft).toDouble();
            final top = (screenPoint.dy - 20).clamp(
              0.0,
              (constraints.maxHeight - 48).clamp(0.0, double.infinity),
            );
            markers.add(
              Positioned(
                left: left.toDouble(),
                top: top.toDouble(),
                width: labelWidth,
                child: _PlaceLabel(marker: marker, name: name),
              ),
            );
          }

          if (origin case final point?) {
            addPlaceLabel(
              point,
              'A',
              tripState?.originPlace?.name ?? 'Starting point',
            );
          }
          if (destination case final point?) {
            addPlaceLabel(
              point,
              'B',
              tripState?.destinationPlace?.name ?? 'Destination',
            );
          }
          if (ridingLegs != null) {
            for (final entry in ridingLegs) {
              final geometry = entry.value.geometry;
              if (geometry == null || geometry.length < 2) continue;
              for (final marker in [
                (
                  point: entry.value.originPlace?.location ?? geometry.first,
                  icon: Icons.login,
                  label: 'Board',
                ),
                (
                  point:
                      entry.value.destinationPlace?.location ?? geometry.last,
                  icon: Icons.exit_to_app,
                  label: 'Alight',
                ),
              ]) {
                final screenPoint = camera.latLngToScreenOffset(marker.point);
                markers.add(
                  Positioned(
                    left: screenPoint.dx - 12,
                    top: screenPoint.dy - 12,
                    width: 24,
                    height: 24,
                    child: _StopMarker(
                      icon: marker.icon,
                      description:
                          '${marker.label} at ${entry.value.routeName}',
                    ),
                  ),
                );
              }
            }
          }
          return IgnorePointer(child: Stack(children: markers));
        },
      ),
    );
  }

  void _fitSelectedGeometry({bool segmentChanged = false}) {
    final controller = mapController;
    if (!_mapReady || controller == null) return;
    final selectedLeg = selectedLegIndex;
    final points =
        segmentChanged &&
            selectedLeg != null &&
            legs != null &&
            selectedLeg >= 0 &&
            selectedLeg < legs!.length
        ? legs![selectedLeg].geometry ?? const <LatLng>[]
        : routePoints ??
              legs
                  ?.expand((leg) => leg.geometry ?? const <LatLng>[])
                  .toList() ??
              const <LatLng>[];
    if (points.length < 2) return;
    controller.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: _routeFitPadding(MediaQuery.sizeOf(context)),
        maxZoom: MapConfig.maxZoom,
      ),
    );
  }

  String _pathSignature(List<LatLng>? points, List<TransportLeg>? routeLegs) =>
      (points ??
              routeLegs
                  ?.expand((leg) => leg.geometry ?? const <LatLng>[])
                  .toList() ??
              const <LatLng>[])
          .map((point) => '${point.latitude},${point.longitude}')
          .join('|');

  @override
  Widget build(BuildContext context) {
    final styleUrl = MapConfig.cartoStyleUrl;
    final tripState = QuickRouteScope.maybeOf(context);
    final showStationLayer =
        tripState != null && !tripState.simpleMap && _mapZoom >= 15;
    final railStations = tripState?.railStations ?? const [];
    final otherRoutes = tripState == null
        ? const <DemoRoute>[]
        : tripState.routes
              .where((route) => route.id != tripState.selectedRoute.id)
              .toList();
    final path =
        routePoints ??
        legs?.expand((leg) => leg.geometry ?? const <LatLng>[]).toList() ??
        const <LatLng>[];
    final ridingLegs = legs
        ?.asMap()
        .entries
        .where((entry) => entry.value.transportMode != 'Walk')
        .toList();
    final walkingLegs = legs
        ?.asMap()
        .entries
        .where((entry) => entry.value.transportMode == 'Walk')
        .toList();
    final highlightedWalkingLines = [
      if (selectedLegIndex != null &&
          legs != null &&
          selectedLegIndex! >= 0 &&
          selectedLegIndex! < legs!.length &&
          legs![selectedLegIndex!].transportMode == 'Walk' &&
          !legs![selectedLegIndex!].geometryIsApproximate &&
          legs![selectedLegIndex!].geometry != null &&
          legs![selectedLegIndex!].geometry!.length > 1)
        legs![selectedLegIndex!].geometry!,
    ];
    final size = MediaQuery.sizeOf(context);
    final fitPadding = _routeFitPadding(size);
    final hasBounds =
        path.length > 1 && path.any((point) => point != path.first);
    final initialCameraFit = hasBounds
        ? CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(path),
            padding: fitPadding,
            maxZoom: MapConfig.maxZoom,
          )
        : null;
    final routeKey = ValueKey(
      path.map((point) => '${point.latitude},${point.longitude}').join('|'),
    );
    if (styleUrl != null) {
      return Stack(
        children: [
          CartoMapSurface(
            key: routeKey,
            styleUrl: styleUrl,
            center: initialCenter ?? MapConfig.manila,
            zoom: initialZoom ?? MapConfig.initialZoom,
            minZoom: MapConfig.minZoom,
            maxZoom: MapConfig.maxZoom,
            southWest: MapConfig.bounds.southWest,
            northEast: MapConfig.bounds.northEast,
            initialCameraFit: initialCameraFit,
            mapController: mapController,
            onCameraMove: (center) => _handleCameraChanged(center, _mapZoom),
            onMapReady: _handleMapReady,
            lines: [
              for (final route in otherRoutes)
                for (final segment in route.segments)
                  if (segment.path.length > 1 && _canDrawSegment(segment))
                    for (final dash in _patternPaths(
                      segment.path,
                      _unselectedPatternMode(segment.transportMode),
                    ))
                      mapLine(
                        points: dash,
                        color: _modeColorHex(segment.transportMode),
                        width: 3,
                        opacity: 0.4,
                      ),
              if (ridingLegs != null)
                for (final entry in ridingLegs)
                  if (entry.value.geometry != null &&
                      entry.value.geometry!.length > 1 &&
                      _canDrawSegment(entry.value)) ...[
                    for (final pathPart in _patternPaths(
                      entry.value.geometry!,
                      entry.value.transportMode,
                    )) ...[
                      mapLine(
                        points: pathPart,
                        color: '#FFFFFF',
                        width: 9,
                        opacity:
                            selectedLegIndex == null ||
                                selectedLegIndex == entry.key
                            ? 1
                            : 0.45,
                      ),
                      mapLine(
                        points: pathPart,
                        color: _modeColorHex(entry.value.transportMode),
                        width: 5,
                        opacity:
                            selectedLegIndex == null ||
                                selectedLegIndex == entry.key
                            ? 1
                            : 0.45,
                      ),
                    ],
                  ],
              if (legs != null)
                for (final entry in legs!.asMap().entries)
                  if (entry.value.transportMode == 'Walk' &&
                      entry.value.geometry != null &&
                      entry.value.geometry!.length > 1 &&
                      !entry.value.geometryIsApproximate)
                    for (final pathPart in _patternPaths(
                      entry.value.geometry!,
                      'Walk',
                    )) ...[
                      mapLine(points: pathPart, color: '#FFFFFF', width: 8),
                      mapLine(
                        points: pathPart,
                        color: _modeColorHex('Walk'),
                        width: 5,
                      ),
                    ],
            ],
            walkingLines: const [],
            highlightedWalkingLines: highlightedWalkingLines,
            circles: [
              if (origin case final point?)
                mapCircle(
                  point: point,
                  radius: 8,
                  color: '#FFFFFF',
                  strokeColor: '#7A1226',
                  strokeWidth: 3,
                ),
              if (destination case final point?)
                mapCircle(
                  point: point,
                  radius: 8,
                  color: '#7A1226',
                  strokeColor: '#7A1226',
                  strokeWidth: 3,
                ),
              if (legs != null)
                for (final leg in legs!)
                  if (leg.transportMode != 'Walk' &&
                      leg.geometry != null &&
                      leg.geometry!.length > 1) ...[
                    mapCircle(
                      point: leg.originPlace?.location ?? leg.geometry!.first,
                      radius: 5,
                      color: '#FFFFFF',
                      strokeColor: '#35252A',
                      strokeWidth: 2,
                    ),
                    mapCircle(
                      point:
                          leg.destinationPlace?.location ?? leg.geometry!.last,
                      radius: 5,
                      color: '#35252A',
                      strokeColor: '#FFFFFF',
                      strokeWidth: 2,
                    ),
                  ],
            ],
            onMapClick: onTap,
          ),
          Positioned.fill(child: _cartoMarkerOverlay(tripState, ridingLegs)),
          if (showStationLayer)
            const Positioned(
              left: 8,
              bottom: 40,
              child: RailStationMapLegend(),
            ),
          Align(
            alignment: Alignment.bottomRight,
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(6),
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
        ],
      );
    }

    return FlutterMap(
      key: routeKey,
      mapController: mapController,
      options: MapOptions(
        initialCenter: initialCenter ?? MapConfig.manila,
        initialZoom: initialZoom ?? MapConfig.initialZoom,
        initialCameraFit: initialCameraFit,
        cameraConstraint: CameraConstraint.containCenter(
          bounds: MapConfig.bounds,
        ),
        minZoom: MapConfig.minZoom,
        maxZoom: MapConfig.maxZoom,
        onTap: (_, point) => onTap?.call(point),
        onPositionChanged: (camera, _) =>
            _handleCameraChanged(camera.center, camera.zoom),
        onMapReady: _handleMapReady,
      ),
      children: [
        TileLayer(
          urlTemplate: MapConfig.tileUrlTemplate,
          subdomains: MapConfig.tileSubdomains,
          userAgentPackageName: MapConfig.userAgentPackageName,
          maxNativeZoom: MapConfig.maxNativeZoom,
          tileBounds: MapConfig.bounds,
        ),
        if (otherRoutes.isNotEmpty)
          PolylineLayer(
            polylines: [
              for (final route in otherRoutes)
                for (final segment in route.segments)
                  if (segment.path.length > 1 && _canDrawSegment(segment))
                    Polyline(
                      points: segment.path,
                      strokeWidth: 3,
                      color: _modeColor(segment.transportMode)
                          .withValues(alpha: 0.4),
                      pattern: _unselectedRoutePattern(segment.transportMode),
                    ),
            ],
          ),
        if (ridingLegs != null)
          PolylineLayer(
            polylines: [
              for (final entry in ridingLegs)
                if (entry.value.geometry != null &&
                    entry.value.geometry!.length > 1 &&
                    _canDrawSegment(entry.value)) ...[
                  Polyline(
                    points: entry.value.geometry!,
                    strokeWidth: 9,
                    pattern: _ridePattern(entry.value),
                    color: Colors.white.withValues(
                      alpha:
                          selectedLegIndex == null ||
                              selectedLegIndex == entry.key
                          ? 1
                          : 0.3,
                    ),
                  ),
                  Polyline(
                    points: entry.value.geometry!,
                    strokeWidth: 5,
                    color: _modeColor(entry.value.transportMode).withValues(
                      alpha:
                          selectedLegIndex == null ||
                              selectedLegIndex == entry.key
                          ? 1
                          : 0.3,
                    ),
                    pattern: _ridePattern(entry.value),
                  ),
                ],
            ],
          ),
        if (walkingLegs != null)
          PolylineLayer(
            polylines: [
              for (final entry in walkingLegs)
                if (entry.value.geometry != null &&
                    entry.value.geometry!.length > 1 &&
                    !entry.value.geometryIsApproximate) ...[
                  Polyline(
                    points: entry.value.geometry!,
                    strokeWidth: 8,
                    color: Colors.white,
                    pattern: const StrokePattern.dotted(),
                  ),
                  Polyline(
                    points: entry.value.geometry!,
                    strokeWidth: 5,
                    color: const Color(0xFF963F4C),
                    pattern: const StrokePattern.dotted(),
                  ),
                ],
            ],
          ),
        if (highlightedWalkingLines.isNotEmpty)
          PolylineLayer(
            polylines: [
              for (final points in highlightedWalkingLines)
                Polyline(
                  points: points,
                  strokeWidth: 6,
                  color: const Color(0xFFB32635),
                  pattern: const StrokePattern.dotted(),
                ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (showStationLayer)
              for (final station in railStations)
                Marker(
                  point: station.location,
                  width: 20,
                  height: 20,
                  child: RailStationMapMarker(
                    key: ValueKey('rail-station-${station.id}'),
                    name: station.name,
                  ),
                ),
            if (origin case final point?)
              Marker(
                point: point,
                width: 176,
                height: 80,
                alignment: Alignment.bottomCenter,
                child: _MapPin(
                  label: 'A',
                  placeName: tripState?.originPlace?.name ?? 'Starting point',
                ),
              ),
            if (destination case final point?)
              Marker(
                point: point,
                width: 176,
                height: 80,
                alignment: Alignment.bottomCenter,
                child: _MapPin(
                  label: 'B',
                  placeName: tripState?.destinationPlace?.name ?? 'Destination',
                ),
              ),
            if (legs != null)
              for (final place
                  in legs!.expand((leg) => leg.intermediateStops).toSet())
                Marker(
                  point: place.location,
                  width: 16,
                  height: 16,
                  child: const _MapWaypoint(),
                ),
            if (ridingLegs != null)
              for (final entry in ridingLegs)
                if (entry.value.geometry case final geometry?
                    when geometry.length > 1) ...[
                  Marker(
                    point: geometry.first,
                    width: 32,
                    height: 32,
                    child: const _StopMarker(
                      icon: Icons.login,
                      description: 'Board here',
                    ),
                  ),
                  Marker(
                    point: geometry.last,
                    width: 32,
                    height: 32,
                    child: const _StopMarker(
                      icon: Icons.exit_to_app,
                      description: 'Alight here',
                    ),
                  ),
                ],
          ],
        ),
        if (showStationLayer)
          const Positioned(left: 8, bottom: 40, child: RailStationMapLegend()),
        Align(
          alignment: Alignment.bottomRight,
          child: IgnorePointer(
            child: Container(
              margin: const EdgeInsets.all(6),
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
      ],
    );
  }
}

Color _modeColor(String mode) => switch (mode) {
  'LRT-1' => const Color(0xFF7A1226),
  'Jeepney' => const Color(0xFF1F5A7A),
  'E-jeep' => const Color(0xFF8A5700),
  'City bus (PUB)' => const Color(0xFF3D6B45),
  _ => const Color(0xFF963F4C),
};

List<List<LatLng>> _patternPaths(List<LatLng> points, String mode) {
  if (points.length < 2) return const [];
  if (mode == 'LRT-1') return [points];

  const subdivisionsPerEdge = 12;
  final paths = <List<LatLng>>[];
  var pieceIndex = 0;
  for (var edgeIndex = 0; edgeIndex < points.length - 1; edgeIndex++) {
    final start = points[edgeIndex];
    final end = points[edgeIndex + 1];
    for (var piece = 0; piece < subdivisionsPerEdge; piece++) {
      final cyclePosition = pieceIndex % 10;
      final draw = switch (mode) {
        'Jeepney' => pieceIndex % 8 < 4,
        'E-jeep' => cyclePosition < 5 || cyclePosition == 7,
        'City bus (PUB)' || 'Walk' => pieceIndex % 4 == 0,
        _ => true,
      };
      if (draw) {
        final from = piece / subdivisionsPerEdge;
        final to = (piece + 1) / subdivisionsPerEdge;
        paths.add([
          LatLng(
            start.latitude + (end.latitude - start.latitude) * from,
            start.longitude + (end.longitude - start.longitude) * from,
          ),
          LatLng(
            start.latitude + (end.latitude - start.latitude) * to,
            start.longitude + (end.longitude - start.longitude) * to,
          ),
        ]);
      }
      pieceIndex++;
    }
  }
  return paths;
}

String _modeColorHex(String mode) =>
    '#${_modeColor(mode).toARGB32().toRadixString(16).substring(2)}';

StrokePattern _modePattern(String mode) => switch (mode) {
  'LRT-1' => const StrokePattern.solid(),
  'Jeepney' => StrokePattern.dashed(segments: const [10, 5]),
  'E-jeep' => StrokePattern.dashed(segments: const [10, 4, 2, 4]),
  'City bus (PUB)' => const StrokePattern.dotted(),
  _ => const StrokePattern.solid(),
};

String _unselectedPatternMode(String mode) => switch (mode) {
  'Jeepney' || 'E-jeep' || 'City bus (PUB)' || 'Walk' => mode,
  _ => 'Jeepney',
};

StrokePattern _unselectedRoutePattern(String mode) => switch (mode) {
  'LRT-1' || 'LRT-2' => StrokePattern.dashed(segments: const [10, 5]),
  'Walk' => const StrokePattern.dotted(),
  'Jeepney' || 'E-jeep' || 'City bus (PUB)' => _modePattern(mode),
  _ => StrokePattern.dashed(segments: const [10, 5]),
};

StrokePattern _ridePattern(TransportLeg leg) => leg.geometryIsApproximate
    ? StrokePattern.dashed(segments: const [5, 5])
    : _modePattern(leg.transportMode);

bool _canDrawSegment(TransportLeg segment) =>
    !segment.geometryIsApproximate || segment.geometryIsRoutedApproximation;

class _StopMarker extends StatelessWidget {
  const _StopMarker({required this.icon, required this.description});

  final IconData icon;
  final String description;

  @override
  Widget build(BuildContext context) => Semantics(
    label: description,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF35252A),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Center(child: Icon(icon, color: Colors.white, size: 15)),
    ),
  );
}

class _MapPin extends StatelessWidget {
  const _MapPin({required this.label, required this.placeName});

  final String label;
  final String placeName;

  @override
  Widget build(BuildContext context) {
    final color = _endpointColor(label);
    return Semantics(
      label: 'Point $label, $placeName',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: _PlaceLabel(marker: label, name: placeName),
          ),
          const SizedBox(height: 4),
          Container(
            key: ValueKey('route-map-endpoint-pin-$label'),
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(color: Color(0x33000000), blurRadius: 6),
              ],
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaceLabel extends StatelessWidget {
  const _PlaceLabel({required this.marker, required this.name});

  final String marker;
  final String name;

  @override
  Widget build(BuildContext context) {
    final color = _endpointColor(marker);
    return Semantics(
      label: 'Point $marker, $name',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4)],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(5),
                ),
                alignment: Alignment.center,
                child: Text(
                  marker,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF35252A),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _endpointColor(String marker) =>
    marker == 'A' ? const Color(0xFF00695C) : const Color(0xFFB54708);

class _MapWaypoint extends StatelessWidget {
  const _MapWaypoint();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: const Color(0xFF7A1226), width: 2),
    ),
  );
}
