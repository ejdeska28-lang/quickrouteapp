import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/data/mock_routes.dart' show Segment;
import 'package:quickroute/data/place_repository.dart' show Place, PlaceType;
import 'package:quickroute/widgets/route_map_panel.dart';

void main() {
  testWidgets('A and B endpoint pins use distinct colors', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 400,
          height: 600,
          child: RouteMapPanel(
            origin: LatLng(14.58, 120.98),
            destination: LatLng(14.60, 121.00),
          ),
        ),
      ),
    );

    final originPin = tester.widget<Container>(
      find.byKey(const ValueKey('route-map-endpoint-pin-A')),
    );
    final destinationPin = tester.widget<Container>(
      find.byKey(const ValueKey('route-map-endpoint-pin-B')),
    );
    expect(
      (originPin.decoration! as BoxDecoration).color,
      const Color(0xFF00695C),
    );
    expect(
      (destinationPin.decoration! as BoxDecoration).color,
      const Color(0xFFB54708),
    );
  });

  testWidgets('does not draw a direct line without an itinerary', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 400,
          height: 600,
          child: RouteMapPanel(
            origin: LatLng(14.58, 120.98),
            destination: LatLng(14.60, 121.00),
          ),
        ),
      ),
    );

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(
      map.children.whereType<PolylineLayer>().expand(
        (layer) => layer.polylines,
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('draws road-routed transit geometry as an approximation', (
    tester,
  ) async {
    const geometry = [
      LatLng(14.58, 120.98),
      LatLng(14.59, 120.99),
      LatLng(14.60, 121.00),
    ];
    const ride = Segment(
      transportMode: 'Jeepney',
      origin: 'Origin',
      destination: 'Destination',
      direction: 'Jeepney',
      estimatedMinutes: 10,
      fare: 20,
      geometry: geometry,
      geometryIsApproximate: true,
      geometryIsRoutedApproximation: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 400,
          height: 600,
          child: RouteMapPanel(
            origin: LatLng(14.58, 120.98),
            destination: LatLng(14.60, 121.00),
            legs: [ride],
          ),
        ),
      ),
    );

    final polylines = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .children
        .whereType<PolylineLayer>()
        .expand((layer) => layer.polylines);
    expect(
      polylines.any((line) => line.points.length == geometry.length),
      isTrue,
    );
  });

  testWidgets('does not draw a straight-line transit fallback', (tester) async {
    const ride = Segment(
      transportMode: 'Jeepney',
      origin: 'Origin',
      destination: 'Destination',
      direction: 'Jeepney',
      estimatedMinutes: 10,
      fare: 20,
      geometry: [LatLng(14.58, 120.98), LatLng(14.60, 121.00)],
      geometryIsApproximate: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 400,
          height: 600,
          child: RouteMapPanel(
            origin: LatLng(14.58, 120.98),
            destination: LatLng(14.60, 121.00),
            legs: [ride],
          ),
        ),
      ),
    );

    final polylines = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .children
        .whereType<PolylineLayer>()
        .expand((layer) => layer.polylines);
    expect(polylines, isEmpty);
  });

  testWidgets('boarding markers use itinerary stops, not shape vertices', (
    tester,
  ) async {
    const boarding = Place(
      id: 'boarding',
      name: 'Boarding stop',
      area: 'Manila',
      type: PlaceType.station,
      location: LatLng(14.581, 120.981),
    );
    const alighting = Place(
      id: 'alighting',
      name: 'Alighting stop',
      area: 'Manila',
      type: PlaceType.station,
      location: LatLng(14.599, 121.001),
    );
    final ride = Segment(
      transportMode: 'LRT-1',
      origin: boarding.name,
      destination: alighting.name,
      direction: 'LRT-1',
      estimatedMinutes: 10,
      fare: 20,
      originPlace: boarding,
      destinationPlace: alighting,
      geometry: const [LatLng(14.5805, 120.9805), LatLng(14.5995, 121.0005)],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 600,
          child: RouteMapPanel(
            origin: boarding.location,
            destination: alighting.location,
            legs: [ride],
          ),
        ),
      ),
    );

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    final markerPoints = map.children
        .whereType<MarkerLayer>()
        .single
        .markers
        .map((marker) => marker.point);
    expect(markerPoints, contains(boarding.location));
    expect(markerPoints, contains(alighting.location));
  });
}
