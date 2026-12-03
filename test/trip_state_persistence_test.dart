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
}

Widget _stateHost(QuickRouteState state) => QuickRouteScope(
  notifier: state,
  child: const MaterialApp(home: SizedBox.shrink()),
);
