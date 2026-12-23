import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('persists saved and recent Nominatim places', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const place = Place(
      id: 'osm-node-123',
      name: 'EAC Manila',
      area: 'Manila',
      type: PlaceType.school,
      location: LatLng(14.5824, 120.9863),
    );
    final firstState = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(_stateHost(firstState));
    await tester.pumpAndSettle();
    await firstState.toggleSavedPlace(place);
    await firstState.recordRecentPlace(place);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    firstState.dispose();

    final restoredState = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(_stateHost(restoredState));
    await tester.pumpAndSettle();

    expect(
      restoredState.savedPlaces.map((saved) => saved.id),
      contains(place.id),
    );
    expect(
      restoredState.recentPlaces.map((recent) => recent.id),
      contains(place.id),
    );
    expect(
      restoredState.savedPlaces
          .singleWhere((saved) => saved.id == place.id)
          .location,
      place.location,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    restoredState.dispose();
  });

  testWidgets('persists saved routes and completed trip history', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const origin = Place(
      id: 'origin-place',
      name: 'Origin',
      area: 'Manila',
      type: PlaceType.stop,
      location: LatLng(14.560, 120.980),
    );
    const destination = Place(
      id: 'destination-place',
      name: 'Destination',
      area: 'Manila',
      type: PlaceType.stop,
      location: LatLng(14.570, 120.980),
    );
    final firstState = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(_stateHost(firstState));
    await tester.pumpAndSettle();
    firstState
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    await tester.pumpAndSettle();

    expect(firstState.routes, isNotEmpty);
    final route = firstState.routes.firstWhere(
      (candidate) => candidate.legs.any((leg) => leg.transportMode != 'Walk'),
      orElse: () => firstState.routes.first,
    );
    firstState.selectRoute(route);
    await firstState.toggleSavedRoute(route);
    firstState.startNavigation();
    firstState.finishNavigation();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    firstState.dispose();

    final restoredState = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(_stateHost(restoredState));
    await tester.pumpAndSettle();

    expect(restoredState.savedRoutes, isNotEmpty);
    expect(restoredState.savedRoutes.first.id, route.id);
    expect(restoredState.tripHistory, isNotEmpty);
    expect(restoredState.tripHistory.first.completed, isTrue);
    expect(restoredState.tripHistory.first.route.originPlace?.id, origin.id);

    await tester.pumpWidget(const SizedBox.shrink());
    restoredState.dispose();
  });
}

Widget _stateHost(QuickRouteState state) => QuickRouteScope(
  notifier: state,
  child: const MaterialApp(home: SizedBox.shrink()),
);
