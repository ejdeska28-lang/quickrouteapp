import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ignores stale results after changing search filters', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _DeferredPlaceRepository();
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: QuickRouteScope(
          notifier: state,
          child: Scaffold(
            body: InlineLocationSearchField(
              isOrigin: true,
              currentPlace: null,
              otherPlace: null,
              onSelected: (_) {},
              onClear: () {},
              repository: repository,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'EAC');
    await tester.pump(const Duration(milliseconds: 1));
    expect(repository.pendingSearches, hasLength(1));

    await tester.tap(find.text('Stations'));
    await tester.pump();
    expect(repository.pendingSearches, hasLength(2));

    const station = Place(
      id: 'station',
      name: 'EAC Station',
      area: 'Manila',
      type: PlaceType.station,
      location: LatLng(14.5824, 120.9863),
    );
    const landmark = Place(
      id: 'landmark',
      name: 'EAC Landmark',
      area: 'Manila',
      type: PlaceType.landmark,
      location: LatLng(14.5825, 120.9864),
    );
    repository.pendingSearches[1].completer.complete([station]);
    await tester.pump();
    repository.pendingSearches[0].completer.complete([landmark]);
    await tester.pump();

    final stationName = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == station.name,
    );
    final landmarkName = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == landmark.name,
    );
    expect(stationName, findsOneWidget);
    expect(landmarkName, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
}

class _DeferredPlaceRepository implements PlaceRepository {
  final pendingSearches =
      <({PlaceFilter filter, Completer<List<Place>> completer})>[];

  @override
  Duration get debounceDuration => Duration.zero;

  @override
  Future<List<Place>> search(
    String query, {
    PlaceFilter filter = PlaceFilter.all,
  }) {
    final completer = Completer<List<Place>>();
    pendingSearches.add((filter: filter, completer: completer));
    return completer.future;
  }

  @override
  List<Place> getRecentPlaces() => const [];

  @override
  List<Place> getSavedPlaces() => const [];
}
