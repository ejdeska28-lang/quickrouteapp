import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/map_config.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_places.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/data/transit_fare_rules.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:quickroute/screens/map_screen.dart';
import 'package:quickroute/screens/prototype_screens.dart';
import 'package:quickroute/screens/transit_planner_screen.dart';
import 'package:quickroute/services/osrm_routing_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_gtfs_planner.dart';
import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('map attribution stays clear of the phone save-trip control', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 800);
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
    state.selectRoute(state.routes.first);

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(home: Scaffold(body: TripDetailsSheet())),
      ),
    );
    await tester.pumpAndSettle();

    final attribution = find.text(MapConfig.attribution);
    final saveButton = find.text('Save trip');
    expect(attribution, findsOneWidget);
    expect(saveButton, findsOneWidget);
    expect(
      tester.getRect(attribution).bottom,
      lessThanOrEqualTo(tester.getRect(saveButton).top),
    );
    expect(tester.takeException(), isNull);
  });

  test('mock place search ranks and filters local places', () async {
    final repository = MockPlaceRepository(places: mockPlaces);

    final matches = await repository.search('eac');
    final stations = await repository.search(
      'santa cruz',
      filter: PlaceFilter.stations,
    );
    final accented = await repository.search('santá crúz');

    expect(matches.first.id, 'eac');
    expect(stations, isNotEmpty);
    expect(stations.every((place) => place.type == PlaceType.station), isTrue);
    expect(accented, isNotEmpty);
  });

  test('planner starts empty until both places are chosen', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await state.transitDataReady;
    expect(state.hasActiveTrip, isFalse);
    expect(state.routes, isEmpty);
    expect(state.selectedRouteGeometry, isEmpty);
  });

  test('selected departure time is applied to GTFS service lookup', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 12, 6, 0, 41),
    );
    await state.transitDataReady;
    await Future<void>.delayed(Duration.zero);
    await state.setPreferredTransports({'LRT-1'});
    await state.setMaximumWalkingDistance(0);
    final origin = Place(
      id: 'vito-cruz',
      name: 'Vito Cruz LRT',
      area: 'Manila',
      type: PlaceType.station,
      location: const LatLng(14.5636, 120.995),
    );
    final destination = Place(
      id: 'pedro-gil',
      name: 'Pedro Gil LRT',
      area: 'Manila',
      type: PlaceType.station,
      location: const LatLng(14.5763, 120.988),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.routes, hasLength(1));
    expect(state.routes.single.legs.single.transportMode, 'Walk');
    final selectedDeparture = DateTime(2026, 12, 7, 8);
    await state.setDepartureTime(selectedDeparture);

    expect(state.routes, isNotEmpty);
    expect(state.selectedDepartureTime, selectedDeparture);
    expect(state.selectedRoute.departureTime, selectedDeparture);
    expect(state.departureChoice, 'Dec 7 · 8:00 AM');

    final restoredState = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 12, 6, 0, 41),
    );
    await restoredState.transitDataReady;
    expect(restoredState.selectedDepartureTime, selectedDeparture);
    expect(restoredState.departureChoice, 'Dec 7 · 8:00 AM');
    restoredState.dispose();

    await state.setDepartureTime(DateTime(2027, 12, 7, 8));
    expect(state.departureChoice, 'Dec 7, 2027 · 8:00 AM');
  });

  test('choosing a new trip before preferences load keeps Leave now', () async {
    SharedPreferences.setMockInitialValues({
      'quickroute.departure': '2026-12-07T08:00:00.000',
    });
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 12, 6, 0, 41),
    );
    addTearDown(state.dispose);
    state
      ..setOriginPlace(mockPlaces.firstWhere((place) => place.id == 'sampaloc'))
      ..setDestinationPlace(
        mockPlaces.firstWhere((place) => place.id == 'taft-pedro-gil'),
      );

    await state.transitDataReady;

    expect(state.selectedDepartureTime, isNull);
    expect(state.departureChoice, 'Leave now');
  });

  test(
    'shows only services available now and always includes walking',
    () async {
      SharedPreferences.setMockInitialValues({});
      final planner = LocalGtfsPlanner.fromCsvTexts(
        stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,North Terminal,14.56,120.98
B,South Terminal,14.57,120.98
''',
        routes: '''
route_id,route_short_name,route_long_name
L1,LRT-1,LRT service
J1,J1,Jeepney service
''',
        trips: '''
trip_id,route_id
L1-trip,L1
J1-trip,J1
''',
        stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
L1-trip,1,A,06:00:00,06:00:00
L1-trip,2,B,06:20:00,06:20:00
J1-trip,1,A,06:00:00,06:00:00
J1-trip,2,B,06:25:00,06:25:00
''',
        frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
L1-trip,06:00:00,22:00:00,600,0
J1-trip,05:00:00,23:59:00,900,0
''',
        routeModes: '''
route_id,mode
L1,lrt1
J1,jeepney
''',
        fareConfig: '''
{
  "modes": {},
  "fare_categories": {
    "traditional_puj": {
      "calculation": "base_plus_succeeding_km",
      "base_fare": 14,
      "base_distance_km": 4,
      "succeeding_km_rate": 2,
      "discounted_base_fare": 11.2,
      "discounted_succeeding_km_rate": 1.6,
      "rounding_increment": 0.25,
      "maximum_table_distance_km": 50,
      "source_document": "fixture",
      "effective_date": "2026-09-28"
    }
  }
}
''',
      );
      var now = DateTime(2026, 12, 7, 23);
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
        gtfsLoader: () async => planner,
        clock: () => now,
      );
      addTearDown(state.dispose);
      await state.transitDataReady;
      await Future<void>.delayed(Duration.zero);

      final origin = Place(
        id: 'origin',
        name: 'North Terminal',
        area: 'Manila',
        type: PlaceType.stop,
        location: const LatLng(14.56, 120.98),
      );
      final destination = Place(
        id: 'destination',
        name: 'South Terminal',
        area: 'Manila',
        type: PlaceType.stop,
        location: const LatLng(14.57, 120.98),
      );
      state
        ..setOriginPlace(origin)
        ..setDestinationPlace(destination);

      var availableModes = state.routes
          .expand((route) => route.legs)
          .map((leg) => leg.transportMode)
          .toSet();
      expect(availableModes, contains('Walk'));
      expect(availableModes, contains('Jeepney'));
      expect(availableModes, isNot(contains('LRT-1')));

      await state.setDepartureTime(DateTime(2026, 12, 7, 21));
      expect(state.selectedDepartureTime, DateTime(2026, 12, 7, 21));
      availableModes = state.routes
          .expand((route) => route.legs)
          .map((leg) => leg.transportMode)
          .toSet();
      expect(availableModes, contains('LRT-1'));

      now = DateTime(2026, 12, 7, 23);
      state.setDestinationPlace(
        Place(
          id: 'new-destination',
          name: destination.name,
          area: destination.area,
          type: destination.type,
          location: destination.location,
        ),
      );
      expect(state.selectedDepartureTime, isNull);
      expect(state.departureChoice, 'Leave now');
      availableModes = state.routes
          .expand((route) => route.legs)
          .map((leg) => leg.transportMode)
          .toSet();
      expect(availableModes, contains('Walk'));
      expect(availableModes, contains('Jeepney'));
      expect(availableModes, isNot(contains('LRT-1')));
    },
  );

  test('recentring home map preserves the selected trip endpoints', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    await state.transitDataReady;
    final origin = Place(
      id: 'origin',
      name: 'North Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.56, 120.98),
    );
    final destination = Place(
      id: 'destination',
      name: 'South Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.57, 120.98),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    final routeId = state.selectedRoute.id;

    state.recenterHomeMap();

    expect(state.originPlace, origin);
    expect(state.destinationPlace, destination);
    expect(state.selectedRoute.id, routeId);
  });

  test('Sampaloc to EAC plans only paths within the walking limit', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    await state.transitDataReady;
    final origin = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    final destination = mockPlaces.firstWhere((place) => place.id == 'eac');

    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.routes, isNotEmpty);
    expect(
      state.routes
          .where(
            (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
          )
          .every(
            (route) =>
                route.dataSource == 'Sakay.ph / DOTC GTFS (2013–2015)' &&
                route.walkingDistance <= state.maximumWalkingDistance,
          ),
      isTrue,
    );
    expect(
      state.routes.any(
        (route) => route.legs.every((leg) => leg.transportMode == 'Walk'),
      ),
      isTrue,
    );
  });

  test(
    'selected route replaces approximate lines with OSRM geometry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final geometryService = FakeRouteGeometryService();
      final state = QuickRouteState(
        routeGeometryService: geometryService,
        clock: () => DateTime(2026, 6, 1, 8),
      );
      await state.transitDataReady;
      state
        ..setOriginPlace(
          mockPlaces.firstWhere((place) => place.id == 'sampaloc'),
        )
        ..setDestinationPlace(
          mockPlaces.firstWhere((place) => place.id == 'taft-pedro-gil'),
        );
      final roadRoute = state.routes.firstWhere(
        (route) => route.legs.any((leg) => leg.transportMode == 'Jeepney'),
      );

      state.selectRoute(roadRoute);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(geometryService.profiles, contains(OsrmProfile.walking));
      expect(geometryService.profiles, contains(OsrmProfile.driving));
      expect(state.isRouteGeometryLoading, isFalse);
      expect(
        state.routeGeometryNotice,
        contains(
          'road-transit lines follow the road network as approximations',
        ),
      );
      expect(state.selectedRoute.geometry?.first, state.originPlace?.location);
      expect(
        state.selectedRoute.geometry?.last,
        state.destinationPlace?.location,
      );
      final selectedRide = state.selectedRoute.legs.singleWhere(
        (leg) => leg.transportMode != 'Walk',
      );
      expect(selectedRide.geometryIsApproximate, isTrue);
      expect(selectedRide.geometryIsRoutedApproximation, isTrue);
      expect(
        state.selectedRoute.legs
            .where((leg) => leg.transportMode == 'Walk')
            .every(
              (leg) => !leg.geometryIsApproximate && leg.durationAvailable,
            ),
        isTrue,
      );
      final originalRide = roadRoute.legs.singleWhere(
        (leg) => leg.transportMode != 'Walk',
      );
      expect(selectedRide.path.first, originalRide.path.first);
      expect(selectedRide.path.last, originalRide.path.last);
      expect(
        selectedRide.path,
        containsAll(
          originalRide.intermediateStops.map((stop) => stop.location),
        ),
      );
    },
  );

  test('OSRM failures keep the preview route and show a notice', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(
        failureMessage: 'Service unavailable',
      ),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    await state.transitDataReady;
    state
      ..setOriginPlace(mockPlaces.firstWhere((place) => place.id == 'sampaloc'))
      ..setDestinationPlace(
        mockPlaces.firstWhere((place) => place.id == 'taft-pedro-gil'),
      );
    final route = state.routes.firstWhere(
      (candidate) =>
          candidate.legs.any((leg) => leg.transportMode == 'Jeepney'),
    );
    final approximateGeometry = route.geometry;

    state.selectRoute(route);
    await Future<void>.delayed(const Duration(milliseconds: 1));

    expect(state.selectedRoute.geometry, approximateGeometry);
    expect(state.routeGeometryNotice, contains('Service unavailable'));
    expect(state.isRouteGeometryLoading, isFalse);
  });

  testWidgets('selecting From and To automatically opens trip details', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: TransitPlannerScreen(
            repository: MockPlaceRepository(places: mockPlaces),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Bambang');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    final bambang = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'Bambang Station',
    );
    expect(bambang, findsOneWidget);
    await tester.tap(bambang);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'EAC');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    final eac = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'EAC Manila',
    );
    expect(eac, findsOneWidget);
    await tester.tap(eac);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(state.originPlace?.id, 'bambang');
    expect(state.destinationPlace?.id, 'eac');
    expect(find.text('Trip Details'), findsOneWidget);
    expect(state.hasActiveTrip, isTrue);

    await tester.tap(find.text('Leave now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Choose date & time'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('From suggestion selects and map stays interactive', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    var mapPointerEvents = 0;

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => mapPointerEvents++,
                  child: const QuickRouteMapScreen(showNavigationChrome: false),
                ),
              ),
              TransitPlannerScreen(
                showNavigationChrome: false,
                repository: MockPlaceRepository(places: mockPlaces),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Bambang');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    await tester.tapAt(const Offset(500, 200));
    expect(mapPointerEvents, 1);
    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Bambang');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    final suggestion = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'Bambang Station',
    );
    await tester.tap(suggestion);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(state.originPlace?.id, 'bambang');
    expect(find.text('Directions from here'), findsNothing);
    expect(find.text('Directions to here'), findsNothing);
  });

  testWidgets('dragging the map in Pin on map changes its camera centre', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    final controller = MapController();
    final mapReady = ValueNotifier(false);
    final mapCenter = ValueNotifier(const LatLng(14.5995, 120.9842));
    final pinMode = ValueNotifier(false);
    var mapPointerEvents = 0;

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (_) => mapPointerEvents++,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: pinMode,
                    builder: (context, isPinMode, _) => QuickRouteMapScreen(
                      showNavigationChrome: false,
                      showHomeContent: false,
                      showMapControls: !isPinMode,
                      cameraFitEnabled: false,
                      mapController: controller,
                      pinMode: isPinMode,
                      onMapReadyChanged: (ready) => mapReady.value = ready,
                      onCameraChanged: (center) => mapCenter.value = center,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: TransitPlannerScreen(
                  showNavigationChrome: false,
                  mapController: controller,
                  mapReady: mapReady,
                  mapCenter: mapCenter,
                  pinMode: pinMode,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(TextField).first);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.tap(find.text('Pin on map').first);
    await tester.pump();
    expect(find.text('Confirm'), findsOneWidget);

    expect(find.byType(FlutterMap), findsOneWidget);
    final before = controller.camera.center;

    await tester.drag(find.byType(FlutterMap), const Offset(140, 0));
    await tester.pump(const Duration(milliseconds: 150));

    expect(mapPointerEvents, greaterThan(0));
    expect(controller.camera.center, isNot(before));
    expect(pinMode.value, isTrue);
    await tester.tap(find.text('Confirm'));
    await tester.pump();
    await tester.pump();
    expect(pinMode.value, isFalse);
    expect(state.originPlace?.name, startsWith('Near '));
    semantics.dispose();
  });

  test('routes use distinct nearby stops and only available modes', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    await state.transitDataReady;
    final origin = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    final destination = mockPlaces.firstWhere(
      (place) => place.id == 'taft-pedro-gil',
    );

    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.modeRoutes, isNotEmpty);
    final transitRoutes = state.modeRoutes.where(
      (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(
      transitRoutes.every((route) {
        final rides = route.legs
            .where((leg) => leg.transportMode != 'Walk')
            .toList();
        final allFaresKnown = rides.every(
          (leg) => leg.fareForPassenger('Regular') != null,
        );
        return route.dataSource == 'Sakay.ph / DOTC GTFS (2013–2015)' &&
            route.geometry != null &&
            route.geometry!.length >= 2 &&
            rides.isNotEmpty &&
            (allFaresKnown
                ? route.totalFare ==
                      rides.fold<double>(0, (total, leg) => total + leg.fare)
                : route.fareForPassenger('Regular') == null);
      }),
      isTrue,
    );

    final farOrigin = mockPlaces.firstWhere((place) => place.id == 'tondo');
    final farDestination = mockPlaces.firstWhere(
      (place) => place.id == 'pup-sta-mesa',
    );
    state
      ..setOriginPlace(farOrigin)
      ..setDestinationPlace(farDestination);
    expect(
      state.modeRoutes.where(
        (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
      ),
      isEmpty,
    );
    expect(state.routes, hasLength(1));
    expect(state.routes.single.legs.single.transportMode, 'Walk');
    expect(state.hasActiveTrip, isTrue);
  });

  test('LRT-only filtering uses GTFS stops and route metadata', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    await state.transitDataReady;
    await state.setPreferredTransports({'LRT-1'});
    await state.setMaximumWalkingDistance(0);
    final origin = Place(
      id: 'vito-cruz',
      name: 'Vito Cruz LRT',
      area: 'Malate',
      type: PlaceType.area,
      location: const LatLng(14.5636, 120.995),
    );
    final destination = Place(
      id: 'pedro-gil',
      name: 'Pedro Gil LRT',
      area: 'Malate',
      type: PlaceType.area,
      location: const LatLng(14.5763, 120.988),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.modeRoutes, isNotEmpty);
    expect(
      state.modeRoutes.every(
        (route) => route.legs
            .where((leg) => leg.transportMode != 'Walk')
            .every((leg) => leg.transportMode == 'LRT-1'),
      ),
      isTrue,
    );
    final selectedRoute = state.routes.firstWhere(
      (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(selectedRoute.dataSource, 'Sakay.ph / DOTC GTFS (2013–2015)');
    expect(selectedRoute.geometry?.first, selectedRoute.legs.first.path.first);
    expect(selectedRoute.geometry?.last, selectedRoute.legs.last.path.last);
    expect(
      selectedRoute.legs
          .where((leg) => leg.transportMode != 'Walk')
          .every((leg) => leg.originPlace!.id != leg.destinationPlace!.id),
      isTrue,
    );

    state.swapLocations();
    expect(state.originPlace, destination);
    expect(state.destinationPlace, origin);
    expect(
      state.selectedRoute.geometry?.first,
      state.selectedRoute.legs.first.path.first,
    );
  });

  testWidgets('selected route and passenger fare stay synchronized', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    final origin = Place(
      id: 'origin',
      name: 'North Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.56, 120.98),
    );
    final destination = Place(
      id: 'destination',
      name: 'South Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.57, 120.98),
    );

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(body: TripDetailsSheet(onStartNavigation: () {})),
        ),
      ),
    );
    for (
      var attempt = 0;
      attempt < 5 && state.isTransitDataLoading;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    await tester.pump();

    state.selectRoute(
      state.routes.firstWhere(
        (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
      ),
    );
    await state.setPassengerType('Student');
    await tester.pump();

    expect(state.selectedRoute.estimatedMinutes, greaterThan(0));
    expect(state.selectedFare, isNull);
    expect(state.selectedRoute.fareForPassenger('Student'), isNull);
    expect(find.text('Fare comparison'), findsNothing);
    expect(find.text('Per-leg breakdown'), findsNothing);
    expect(find.text('Fare basis'), findsOneWidget);
    expect(find.textContaining('Fare unavailable'), findsWidgets);
    expect(find.textContaining('Save ₱'), findsNothing);
    expect(state.passengerType, 'Student');
    expect(find.text('Regular: ₱14.00'), findsNothing);

    await state.setPassengerType('Regular');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(state.passengerType, 'Regular');
    expect(state.selectedFare, isNull);
  });

  testWidgets('inline search selects a keyboard-highlighted suggestion', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    Place? selected;
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: InlineLocationSearchField(
              isOrigin: false,
              currentPlace: null,
              otherPlace: null,
              onSelected: (place) => selected = place,
              repository: MockPlaceRepository(places: mockPlaces),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'EAC');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    final eacSuggestion = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'EAC Manila',
    );
    expect(eacSuggestion, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(selected?.id, 'eac');
  });

  testWidgets('selected place hides the inactive suggestion count', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    final selectedPlace = mockPlaces.firstWhere((place) => place.id == 'eac');
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: InlineLocationSearchField(
              isOrigin: true,
              currentPlace: selectedPlace,
              otherPlace: null,
              onSelected: (_) {},
              repository: MockPlaceRepository(places: mockPlaces),
            ),
          ),
        ),
      ),
    );

    expect(find.text('0 suggestions'), findsNothing);
    expect(
      find.text('OpenStreetMap Nominatim · public rate limits apply'),
      findsNothing,
    );
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('selecting an area requests a specific nearby stop', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: InlineLocationSearchField(
              isOrigin: true,
              currentPlace: null,
              otherPlace: null,
              onSelected: state.setOriginPlace,
              repository: MockPlaceRepository(places: mockPlaces),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Sampaloc');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    final sampalocSuggestion = find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText() == 'Sampaloc',
    );
    expect(sampalocSuggestion, findsOneWidget);
    await tester.tap(sampalocSuggestion);
    await tester.pumpAndSettle();

    expect(state.originPlace, isNull);
    expect(find.text('Nearest stops to Sampaloc'), findsOneWidget);
  });

  testWidgets('Saved trips actions fit a narrow Account tab', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;
    state
      ..setOriginPlace(
        Place(
          id: 'origin',
          name: 'Origin',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.56, 120.98),
        ),
      )
      ..setDestinationPlace(
        Place(
          id: 'destination',
          name: 'Destination',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.57, 120.98),
        ),
      );
    await tester.pump();
    final route = state.routes.firstWhere(
      (candidate) => candidate.legs.any((leg) => leg.transportMode != 'Walk'),
      orElse: () => state.routes.first,
    );
    await state.toggleSavedRoute(route);

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(home: AccountScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Account'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Account saved trips tab displays and removes saved routes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;
    state
      ..setOriginPlace(
        Place(
          id: 'origin',
          name: 'Origin',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.56, 120.98),
        ),
      )
      ..setDestinationPlace(
        Place(
          id: 'destination',
          name: 'Destination',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.57, 120.98),
        ),
      );
    await tester.pump();
    final route = state.routes.firstWhere(
      (candidate) => candidate.legs.any((leg) => leg.transportMode != 'Walk'),
      orElse: () => state.routes.first,
    );
    final fareRange = const FareRange(
      currency: 'PHP',
      minimum: 30,
      maximum: 38.5,
      status: 'provisional',
      fareBasis: {
        'passenger': 'regular',
        'discounted_ranges': {
          'student': {'minimum': 24, 'maximum': 30},
          'senior': {'minimum': 24, 'maximum': 30},
          'pwd': {'minimum': 24, 'maximum': 30},
        },
      },
      distanceSource: 'osrm_driving_approximation',
      distanceStatus: 'available',
      availabilityReasons: [],
      assumptions: [],
      fractionalDistanceMethod: 'adjacent_whole_kilometre_scenarios',
      note: 'Provisional estimated range.',
    );
    final fareQuote = FareQuote(
      regular: null,
      student: null,
      senior: null,
      pwd: null,
      source: 'Test fare source',
      effectiveDate: null,
      note: 'Provisional estimated range.',
      fareRange: fareRange,
    );
    final routeWithFareRange = route.copyWith(
      legs: [
        for (final leg in route.legs)
          if (leg.transportMode == 'Walk')
            leg
          else
            leg.copyWith(fareQuote: fareQuote),
      ],
      fareRange: fareRange,
    );
    expect(
      routeWithFareRange.legs
          .where((leg) => leg.transportMode != 'Walk')
          .length,
      1,
    );
    await state.setPassengerType('Student');
    await state.toggleSavedRoute(routeWithFareRange);

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(home: AccountScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Saved trips').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove saved trip'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Plan again'), findsOneWidget);
    expect(
      find.textContaining('Estimated · Provisional · Student'),
      findsOneWidget,
    );
    expect(find.textContaining('₱24.00–₱30.00'), findsOneWidget);

    await tester.tap(find.byTooltip('Remove saved trip'));
    await tester.pumpAndSettle();
    expect(find.text('No saved trips yet'), findsOneWidget);
  });

  testWidgets('settings remove nonfunctional controls and clarify prototypes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('Language'), findsNothing);
    expect(find.text('Filipino'), findsNothing);
    expect(find.text('List view of route'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Journey notifications'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Journey notifications'), findsOneWidget);
    expect(find.textContaining('Prototype preference only'), findsOneWidget);
    expect(
      find.textContaining('Voice and vibration alerts are not implemented'),
      findsOneWidget,
    );
  });

  test('accessibility preferences persist locally', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await state.setTextSize('130%');
    await state.setHighContrast(true);
    await state.setReduceMotion(true);
    await state.setLargeTouchTargets(true);
    await state.setColourBlindSafeRoutes(true);
    await state.setStepFreeRoutes(true);
    await state.setNavigationAlerts('Both');
    await state.setJourneyNotifications(false);
    await state.setRouteListView(true);

    final restored = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(restored.textSize, '130%');
    expect(restored.highContrast, isTrue);
    expect(restored.reduceMotion, isTrue);
    expect(restored.largeTouchTargets, isTrue);
    expect(restored.colourBlindSafeRoutes, isTrue);
    expect(restored.stepFreeRoutes, isTrue);
    expect(restored.navigationAlerts, 'Both');
    expect(restored.journeyNotifications, isFalse);
    expect(restored.routeListView, isTrue);
  });
}
