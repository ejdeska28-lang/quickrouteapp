import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_places.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:quickroute/screens/map_screen.dart';
import 'package:quickroute/screens/transit_planner_screen.dart';
import 'package:quickroute/services/osrm_routing_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    await Future<void>.delayed(Duration.zero);
    expect(state.hasActiveTrip, isFalse);
    expect(state.routes, isEmpty);
    expect(state.selectedRouteGeometry, isEmpty);
  });

  test('Sampaloc to EAC respects the walking limit', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await Future<void>.delayed(Duration.zero);
    final origin = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    final destination = mockPlaces.firstWhere((place) => place.id == 'eac');

    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.routes, isEmpty);
    expect(state.hasActiveTrip, isFalse);
  });

  test(
    'selected route replaces approximate lines with OSRM geometry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final geometryService = FakeRouteGeometryService();
      final state = QuickRouteState(routeGeometryService: geometryService);
      await Future<void>.delayed(Duration.zero);
      state
        ..setOriginPlace(
          mockPlaces.firstWhere((place) => place.id == 'sampaloc'),
        )
        ..setDestinationPlace(
          mockPlaces.firstWhere((place) => place.id == 'eac'),
        );
      final roadRoute = state.routes.firstWhere(
        (route) => route.legs.any((leg) => leg.transportMode == 'Jeepney'),
      );

      state.selectRoute(roadRoute);
      await Future<void>.delayed(const Duration(milliseconds: 1));

      expect(geometryService.profiles, contains(OsrmProfile.walking));
      expect(geometryService.profiles, contains(OsrmProfile.driving));
      expect(state.isRouteGeometryLoading, isFalse);
      expect(state.routeGeometryNotice, isNull);
      expect(state.selectedRoute.geometry?.first, state.originPlace?.location);
      expect(
        state.selectedRoute.geometry?.last,
        state.destinationPlace?.location,
      );
    },
  );

  test('OSRM failures keep the preview route and show a notice', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(
        failureMessage: 'Service unavailable',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    state
      ..setOriginPlace(mockPlaces.firstWhere((place) => place.id == 'sampaloc'))
      ..setDestinationPlace(mockPlaces.firstWhere((place) => place.id == 'eac'));
    final route = state.routes.firstWhere(
      (candidate) => candidate.legs.any(
        (leg) => leg.transportMode == 'Jeepney',
      ),
    );
    final approximateGeometry = route.geometry;

    state.selectRoute(route);
    await Future<void>.delayed(const Duration(milliseconds: 1));

    expect(state.selectedRoute.geometry, approximateGeometry);
    expect(state.routeGeometryNotice, contains('Service unavailable'));
    expect(state.isRouteGeometryLoading, isFalse);
  });

  testWidgets('selecting From and To enables Find routes', (tester) async {
    SharedPreferences.setMockInitialValues({});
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
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();

    expect(state.originPlace?.id, 'bambang');
    expect(state.destinationPlace?.id, 'eac');
    final findRoutes = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Find routes'),
    );
    expect(findRoutes.onPressed, isNotNull);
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
                  child: const ColoredBox(color: Colors.white),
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
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(500, 200));
    expect(mapPointerEvents, 1);
    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Bambang');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    final suggestion = find.byWidgetPredicate(
      (widget) =>
          widget is RichText && widget.text.toPlainText() == 'Bambang Station',
    );
    await tester.tap(suggestion);
    await tester.pumpAndSettle();

    expect(state.originPlace?.id, 'bambang');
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
    expect(state.originPlace?.name, 'Pinned location');
    semantics.dispose();
  });

  test('routes use distinct nearby stops and only available modes', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await Future<void>.delayed(Duration.zero);
    final origin = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    final destination = mockPlaces.firstWhere(
      (place) => place.id == 'taft-pedro-gil',
    );

    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.modeRoutes, hasLength(2));
    expect(
      state.modeRoutes.map(
        (route) => route.legs
            .firstWhere((leg) => leg.transportMode != 'Walk')
            .transportMode,
      ),
      containsAll(['Jeepney', 'E-jeep']),
    );
    expect(
      state.modeRoutes.every(
        (route) => route.legs.every((leg) => !leg.origin.contains('waypoint')),
      ),
      isTrue,
    );
    expect(
      state.modeRoutes.every((route) {
        final walks = route.legs
            .where((leg) => leg.transportMode == 'Walk')
            .toList();
        final rides = route.legs
            .where((leg) => leg.transportMode != 'Walk')
            .toList();
        return walks.length == 2 &&
            walks.every(
              (leg) =>
                  (leg.walkingDistance ?? 0) >= 100 &&
                  (leg.walkingDistance ?? 0) <= 400,
            ) &&
            rides.every(
              (leg) => leg.originPlace!.id != leg.destinationPlace!.id,
            ) &&
            route.walkingDistance ==
                walks.fold<int>(
                  0,
                  (total, leg) => total + (leg.walkingDistance ?? 0),
                ) &&
            route.totalFare ==
                rides.fold<double>(0, (total, leg) => total + leg.fare);
      }),
      isTrue,
    );
    expect(
      state.routes.any((route) => route.title == 'Only option found'),
      isFalse,
    );

    final farOrigin = mockPlaces.firstWhere((place) => place.id == 'tondo');
    final farDestination = mockPlaces.firstWhere(
      (place) => place.id == 'pup-sta-mesa',
    );
    state
      ..setOriginPlace(farOrigin)
      ..setDestinationPlace(farDestination);
    expect(state.modeRoutes, isEmpty);
    expect(state.routes, isEmpty);
    expect(state.hasActiveTrip, isFalse);
  });

  test('a lone valid LRT route is clearly identified', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await Future<void>.delayed(Duration.zero);
    final origin = Place(
      id: 'near-bambang',
      name: 'North of Bambang',
      area: 'Santa Cruz',
      type: PlaceType.area,
      location: const LatLng(14.6122, 120.982),
    );
    final destination = Place(
      id: 'near-pedro-gil',
      name: 'South of Pedro Gil',
      area: 'Malate',
      type: PlaceType.area,
      location: const LatLng(14.5748, 120.9877),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);

    expect(state.modeRoutes, hasLength(1));
    expect(state.modeRoutes.single.summary, contains('LRT-1'));
    expect(
      state.routes.single.tags,
      containsAll(['Optimal', 'Fastest', 'Cheapest']),
    );
    expect(state.routes.single.isRecommended, isTrue);
    expect(state.routes.single.geometry?.first, origin.location);
    expect(state.routes.single.geometry?.last, destination.location);
    expect(
      state.routes.single.legs
          .where((leg) => leg.transportMode != 'Walk')
          .every((leg) => leg.originPlace!.id != leg.destinationPlace!.id),
      isTrue,
    );

    state.swapLocations();
    expect(state.originPlace, destination);
    expect(state.destinationPlace, origin);
    expect(state.selectedRoute.geometry?.first, destination.location);
  });

  testWidgets('selected route and passenger fare stay synchronized', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    final origin = Place(
      id: 'near-bambang',
      name: 'North of Bambang',
      area: 'Santa Cruz',
      type: PlaceType.area,
      location: const LatLng(14.6122, 120.982),
    );
    final destination = Place(
      id: 'near-pedro-gil',
      name: 'South of Pedro Gil',
      area: 'Malate',
      type: PlaceType.area,
      location: const LatLng(14.5748, 120.9877),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(body: TripDetailsSheet(onStartNavigation: () {})),
        ),
      ),
    );

    state.selectRoute(state.routes.single);
    await state.setPassengerType('Student');
    await tester.pumpAndSettle();

    expect(state.selectedRoute.estimatedMinutes, greaterThan(0));
    expect(state.selectedRoute.totalFare, greaterThan(0));
    expect(state.selectedFare, state.selectedRoute.totalFare * 0.8);
    await tester.tap(find.text('Fares').last);
    await tester.pumpAndSettle();
    expect(find.text('Student'), findsWidgets);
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
    expect(restored.routeListView, isTrue);
  });
}
