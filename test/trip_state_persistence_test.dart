import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_routes.dart';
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
    final waitRoute = RouteOption(
      id: 'saved-wait-route',
      label: 'Test',
      title: 'Jeepney',
      legs: const [
        Segment(
          transportMode: 'Jeepney',
          origin: 'Origin stop',
          destination: 'Destination stop',
          direction: 'Test route',
          estimatedMinutes: 10,
          waitMinutes: 3,
          fare: 12,
        ),
      ],
      estimatedMinutes: 13,
      totalFare: 12,
      transfers: 0,
      walkingDistance: 0,
      isRecommended: false,
      originPlace: origin,
      destinationPlace: destination,
      departureTime: DateTime(2026, 6, 1, 8),
      waitingMinutes: 3,
    );
    await firstState.toggleSavedRoute(waitRoute);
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
    final restoredWaitRoute = restoredState.savedRoutes.singleWhere(
      (savedRoute) => savedRoute.id == waitRoute.id,
    );
    expect(restoredWaitRoute.legs.single.waitMinutes, 3);
    expect(restoredWaitRoute.durationBreakdownMinutes, 13);
    expect(
      restoredState.savedAtForRoute(restoredState.savedRoutes.first),
      isNotNull,
    );
    expect(restoredState.tripHistory, isNotEmpty);
    expect(restoredState.tripHistory.first.completed, isTrue);
    expect(restoredState.tripHistory.first.route.originPlace?.id, origin.id);

    await tester.pumpWidget(const SizedBox.shrink());
    restoredState.dispose();
  });

  testWidgets(
    'opens and plans saved routes while rejecting incomplete routes',
    (tester) async {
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
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
      );
      addTearDown(state.dispose);
      state
        ..setOriginPlace(origin)
        ..setDestinationPlace(destination);
      await tester.pumpWidget(_stateHost(state));
      await tester.pumpAndSettle();

      const route = RouteOption(
        id: 'saved-test',
        label: 'Saved trip',
        title: 'Test route',
        legs: [
          Segment(
            transportMode: 'Jeepney',
            origin: 'Origin',
            destination: 'Destination',
            direction: 'Test route',
            estimatedMinutes: 20,
            fare: 14,
            originPlace: origin,
            destinationPlace: destination,
            routeName: 'Test jeepney',
            startName: 'Origin',
            endName: 'Destination',
          ),
        ],
        estimatedMinutes: 20,
        totalFare: 14,
        transfers: 0,
        walkingDistance: 100,
        isRecommended: false,
        originPlace: origin,
        destinationPlace: destination,
      );

      expect(state.openSavedRoute(route), isTrue);
      expect(state.showRouteDetails, isTrue);
      expect(state.originPlace?.id, route.originPlace?.id);
      expect(state.destinationPlace?.id, route.destinationPlace?.id);
      expect(state.planSavedRoute(route), isTrue);
      expect(state.originPlace?.id, route.originPlace?.id);
      expect(state.destinationPlace?.id, route.destinationPlace?.id);

      const invalidRoute = RouteOption(
        id: 'invalid',
        label: '',
        title: '',
        legs: [],
        estimatedMinutes: 0,
        totalFare: 0,
        transfers: 0,
        walkingDistance: 0,
        isRecommended: false,
      );
      expect(state.openSavedRoute(invalidRoute), isFalse);
      expect(state.planSavedRoute(invalidRoute), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Widget _stateHost(QuickRouteState state) => QuickRouteScope(
  notifier: state,
  child: const MaterialApp(home: SizedBox.shrink()),
);
