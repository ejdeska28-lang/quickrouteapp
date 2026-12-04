import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:maplibre_gl/maplibre_gl.dart' hide LatLngBounds;

import '../core/map_config.dart';

double clampMapZoom(double zoom, double minZoom, double maxZoom) =>
    zoom.clamp(minZoom, maxZoom).toDouble();

CameraUpdate cameraTo(ll.LatLng point, double zoom) =>
    CameraUpdate.newLatLngZoom(LatLng(point.latitude, point.longitude), zoom);

LineOptions mapLine({
  required List<ll.LatLng> points,
  required String color,
  required double width,
  double opacity = 1,
}) => LineOptions(
  geometry: [
    for (final point in points) LatLng(point.latitude, point.longitude),
  ],
  lineColor: color,
  lineWidth: width,
  lineOpacity: opacity,
);

CircleOptions mapCircle({
  required ll.LatLng point,
  required double radius,
  required String color,
  required String strokeColor,
  required double strokeWidth,
}) => CircleOptions(
  geometry: LatLng(point.latitude, point.longitude),
  circleRadius: radius,
  circleColor: color,
  circleStrokeColor: strokeColor,
  circleStrokeWidth: strokeWidth,
);

SymbolOptions mapLabel({required ll.LatLng point, required String text}) =>
    SymbolOptions(
      geometry: LatLng(point.latitude, point.longitude),
      textField: text,
    );

class CartoMapSurface extends StatefulWidget {
  const CartoMapSurface({
    super.key,
    required this.styleUrl,
    required this.center,
    required this.zoom,
    required this.minZoom,
    required this.maxZoom,
    required this.southWest,
    required this.northEast,
    this.initialCameraFit,
    this.mapController,
    this.lines = const [],
    this.walkingLines = const [],
    this.highlightedWalkingLines = const [],
    this.circles = const [],
    this.symbols = const [],
    this.onMapCreated,
    this.onMapReady,
    this.onStyleLoaded,
    this.onCameraMove,
    this.onLoadTimeout,
    this.onMapClick,
    this.onMapLongPress,
    this.onMarkerTap,
  });

  final String styleUrl;
  final ll.LatLng center;
  final double zoom;
  final double minZoom;
  final double maxZoom;
  final ll.LatLng southWest;
  final ll.LatLng northEast;
  final CameraFit? initialCameraFit;
  final MapController? mapController;
  final List<LineOptions> lines;
  final List<List<ll.LatLng>> walkingLines;
  final List<List<ll.LatLng>> highlightedWalkingLines;
  final List<CircleOptions> circles;
  final List<SymbolOptions> symbols;
  final ValueChanged<MapLibreMapController>? onMapCreated;
  final VoidCallback? onMapReady;
  final VoidCallback? onStyleLoaded;
  final ValueChanged<ll.LatLng>? onCameraMove;
  final VoidCallback? onLoadTimeout;
  final ValueChanged<ll.LatLng>? onMapClick;
  final ValueChanged<ll.LatLng>? onMapLongPress;
  final ValueChanged<ll.LatLng>? onMarkerTap;

  @override
  State<CartoMapSurface> createState() => _CartoMapSurfaceState();
}

class _CartoMapSurfaceState extends State<CartoMapSurface> {
  final MapController _controller = MapController();
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(
      const Duration(seconds: 12),
      () => widget.onLoadTimeout?.call(),
    );
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FlutterMap(
    mapController: widget.mapController ?? _controller,
    options: MapOptions(
      initialCenter: widget.center,
      initialZoom: widget.zoom,
      initialCameraFit: widget.initialCameraFit,
      minZoom: widget.minZoom,
      maxZoom: widget.maxZoom,
      keepAlive: true,
      interactionOptions: const InteractionOptions(
        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
      ),
      cameraConstraint: CameraConstraint.containCenter(
        bounds: LatLngBounds(widget.southWest, widget.northEast),
      ),
      onPositionChanged: (camera, _) =>
          widget.onCameraMove?.call(camera.center),
      onMapReady: () {
        _timeout?.cancel();
        widget.onMapReady?.call();
        widget.onStyleLoaded?.call();
      },
      onTap: (_, point) => widget.onMapClick?.call(point),
      onLongPress: (_, point) => widget.onMapLongPress?.call(point),
    ),
    children: [
      TileLayer(
        urlTemplate: MapConfig.tileUrlTemplate,
        subdomains: MapConfig.tileSubdomains,
        userAgentPackageName: MapConfig.userAgentPackageName,
        maxNativeZoom: MapConfig.maxNativeZoom,
        tileBounds: MapConfig.bounds,
        tileBuilder: (context, tileWidget, tile) => tileWidget,
      ),
      PolylineLayer(
        polylines: [
          for (final line in widget.lines)
            Polyline(
              points: [
                for (final point in line.geometry ?? const [])
                  ll.LatLng(point.latitude, point.longitude),
              ],
              strokeWidth: line.lineWidth ?? 4,
              color: _parseColor(
                line.lineColor,
                Colors.deepPurple,
              ).withValues(alpha: line.lineOpacity ?? 1),
            ),
        ],
      ),
      PolylineLayer(
        polylines: [
          for (final points in widget.highlightedWalkingLines)
            Polyline(
              points: points,
              strokeWidth: 6,
              color: const Color(0xFFB32635),
              pattern: const StrokePattern.dotted(),
            ),
        ],
      ),
      PolylineLayer(
        polylines: [
          for (final points in widget.walkingLines)
            Polyline(
              points: points,
              strokeWidth: 4,
              color: const Color(0xFF963F4C),
              pattern: const StrokePattern.dotted(),
            ),
        ],
      ),
      MarkerLayer(
        markers: [
          for (final circle in widget.circles)
            Marker(
              point: circle.geometry != null
                  ? ll.LatLng(
                      circle.geometry!.latitude,
                      circle.geometry!.longitude,
                    )
                  : widget.center,
              width: (circle.circleRadius ?? 7) * 2,
              height: (circle.circleRadius ?? 7) * 2,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: circle.geometry == null
                      ? null
                      : () => widget.onMarkerTap?.call(
                          ll.LatLng(
                            circle.geometry!.latitude,
                            circle.geometry!.longitude,
                          ),
                        ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _parseColor(circle.circleColor, Colors.white),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _parseColor(
                          circle.circleStrokeColor,
                          const Color(0xFF7A1226),
                        ),
                        width: circle.circleStrokeWidth ?? 2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );

  Color _parseColor(String? value, Color fallback) {
    if (value == null) return fallback;
    final hex = value.replaceFirst('#', '');
    if (hex.length != 6) return fallback;
    return Color(int.parse('FF$hex', radix: 16));
  }
}
