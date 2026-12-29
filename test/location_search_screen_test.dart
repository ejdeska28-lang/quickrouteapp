import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_places.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:quickroute/screens/transit_planner_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_gtfs_planner.dart';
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

  test('uses nearby names for current and legacy pinned places', () {
    final eac = mockPlaces.firstWhere((place) => place.id == 'eac');
    final nearbyPoint = LatLng(
      eac.location.latitude,
      eac.location.longitude + 0.003,
    );
    final nearbyName = pinnedPlaceName(nearbyPoint);
    final legacyPin = Place(
      id: 'legacy-pin',
      name: 'Pinned location',
      area: 'Manila',
      type: PlaceType.area,
      location: nearbyPoint,
    );

    expect(nearbyName, startsWith('Near '));
    expect(displayPlaceName(legacyPin), nearbyName);
    expect(pinnedPlaceName(eac.location), eac.name);
    expect(pinnedPlaceName(const LatLng(14.66, 121.04)), 'Pinned location');
  });

  testWidgets('shows a nearby label for legacy pinned-place suggestions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    addTearDown(state.dispose);
    final eac = mockPlaces.firstWhere((place) => place.id == 'eac');
    final legacyPin = Place(
      id: 'legacy-pin',
      name: 'Pinned location',
      area: 'Manila',
      type: PlaceType.area,
      location: LatLng(eac.location.latitude, eac.location.longitude + 0.003),
    );
    await state.recordRecentPlace(legacyPin);

    await tester.pumpWidget(
      MaterialApp(
        home: QuickRouteScope(
          notifier: state,
          child: Scaffold(
            body: InlineLocationSearchField(
              isOrigin: true,
              currentPlace: legacyPin,
              otherPlace: null,
              onSelected: (_) {},
              repository: _DeferredPlaceRepository(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final displayName = displayPlaceName(legacyPin);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      displayName,
    );
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == displayName,
      ),
      findsOneWidget,
    );
  });

  testWidgets('search suggestions remain selectable above trip details', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
    );
    addTearDown(state.dispose);
    await state.transitDataReady;
    await state.setMaximumWalkingDistance(2000);
    state
      ..setOriginPlace(
        const Place(
          id: 'origin',
          name: 'Origin',
          area: 'Manila',
          type: PlaceType.stop,
          location: LatLng(14.56, 120.98),
        ),
      )
      ..setDestinationPlace(
        const Place(
          id: 'destination',
          name: 'Destination',
          area: 'Manila',
          type: PlaceType.stop,
          location: LatLng(14.57, 120.98),
        ),
      );
    const suggestion = Place(
      id: 'suggestion',
      name: 'Bambang Test Place',
      area: 'Manila',
      type: PlaceType.landmark,
      location: LatLng(14.61, 120.982),
    );

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: TransitPlannerScreen(
            showNavigationChrome: false,
            repository: MockPlaceRepository(places: const [suggestion]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trip Details'), findsOneWidget);

    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Bambang Test Place');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    final result = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == suggestion.name,
    );
    expect(result, findsOneWidget);
    final resultBounds = tester.getRect(result);
    final detailsBounds = tester.getRect(find.text('Trip Details'));
    expect(resultBounds.center.dy, greaterThan(detailsBounds.top));

    await tester.tap(result);
    await tester.pump();
    expect(state.originPlace?.id, suggestion.id);
    expect(tester.takeException(), isNull);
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
