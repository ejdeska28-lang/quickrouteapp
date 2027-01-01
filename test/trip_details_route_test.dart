import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:quickroute/screens/transit_planner_screen.dart';
import 'package:quickroute/services/transit_api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_gtfs_planner.dart';
import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Find routes opens ranked cards and route steps', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    addTearDown(state.dispose);
    final origin = Place(
      id: 'origin',
      name: 'Origin',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.56, 120.98),
    );
    final destination = Place(
      id: 'destination',
      name: 'Destination',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.57, 120.98),
    );
    var showResults = false;
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => state.setOriginPlace(origin),
                        child: const Text('Select From'),
                      ),
                      TextButton(
                        onPressed: () => state.setDestinationPlace(destination),
                        child: const Text('Select To'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => showResults = true),
                        child: const Text('Find routes'),
                      ),
                    ],
                  ),
                  if (showResults)
                    const Expanded(child: TripDetailsSheet(docked: true)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select From'));
    await tester.tap(find.text('Select To'));
    await tester.tap(find.text('Find routes'));
    await tester.pump();

    expect(state.routes, isNotEmpty);
    expect(
      state.routes
          .where(
            (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
          )
          .every((route) => route.dataSource == LocalGtfsPlanner.dataSource),
      isTrue,
    );
    expect(find.textContaining('Optimal'), findsNothing);
    expect(find.text('Fastest'), findsOneWidget);
    expect(find.text('Fastest transit'), findsOneWidget);
    expect(find.textContaining('Cheapest'), findsNothing);
    expect(
      find.text(
        '2013–2015 schedule estimates; current service is unconfirmed.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Fastest'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('All routes'), findsOneWidget);
    expect(find.text('Trip timeline'), findsOneWidget);
    expect(find.text('Fare comparison'), findsNothing);
    expect(find.text('Per-leg breakdown'), findsNothing);
    expect(find.text('Fare basis'), findsOneWidget);
    expect(
      find.text(
        'Includes available wait estimates; extra transfer time is not estimated',
      ),
      findsOneWidget,
    );
    expect(
      state.selectedRoute.durationBreakdownMinutes,
      state.selectedRoute.totalMinutes,
    );
    if (state.selectedRoute.initialWaitingMinutes > 0) {
      expect(find.textContaining('Wait to board'), findsOneWidget);
    }
    if (state.selectedRoute.transferWaitingMinutes > 0) {
      expect(find.textContaining('Transfer wait'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Why estimates?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.textContaining('Live arrivals are unavailable'),
      findsOneWidget,
    );
    expect(find.textContaining('do not prove current service'), findsOneWidget);
    expect(
      find.textContaining('Official operating hours are not live departures'),
      findsOneWidget,
    );
    expect(
      find.text('Start · ${state.selectedRoute.originPlace!.name}'),
      findsOneWidget,
    );
  });

  testWidgets(
    'backend candidates are deduplicated and ranked for each passenger',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final planner = _FixtureTransitPlanner(_rankingFixturePlan());
      addTearDown(planner.close);
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
        gtfsLoader: loadFixtureGtfsPlanner,
        transitPlanner: planner,
      );
      addTearDown(state.dispose);
      await state.transitDataReady;
      await state.setMaximumWalkingDistance(2000);
      state.setOriginPlace(
        Place(
          id: 'origin',
          name: 'Origin',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.56, 120.98),
        ),
      );
      state.setDestinationPlace(
        Place(
          id: 'destination',
          name: 'Destination',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.57, 120.98),
        ),
      );
      await _waitForApi(tester, state);
      await tester.pumpWidget(
        QuickRouteScope(
          notifier: state,
          child: const MaterialApp(
            home: Scaffold(body: TripDetailsSheet(docked: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(state.routes.map((route) => route.id), [
        'route-a',
        'route-b',
        'route-c',
        'walk-origin-destination',
      ]);
      expect(state.routes, hasLength(4));
      expect(state.routes.first.tags, contains('Optimal'));
      expect(state.routes[1].tags, contains('Fastest'));
      expect(state.routes[2].tags, contains('Cheapest'));
      expect(find.textContaining('Cheapest transit'), findsOneWidget);
      expect(
        state.routes
            .where(
              (route) => route.tags.any(
                const {'Optimal', 'Fastest', 'Cheapest'}.contains,
              ),
            )
            .length,
        3,
      );
      expect(
        state.routes.where((route) => route.id == 'route-a'),
        hasLength(1),
      );
      expect(state.routes.any((route) => route.id == 'route-unknown'), isFalse);
      expect(
        state.routes.any((route) => route.id == 'walk-only-candidate'),
        isFalse,
      );
      expect(
        state.routes
            .firstWhere((route) => route.tags.contains('Cheapest'))
            .legs
            .any((leg) => leg.transportMode != 'Walk'),
        isTrue,
      );
      expect(find.text('Jeepney J-A · via España Blvd'), findsOneWidget);
      expect(find.text('Route J-A'), findsOneWidget);
      expect(state.routes.first.fareForPassenger('Regular'), 50);

      final fastestRoute = state.routes.firstWhere(
        (route) => route.id == 'route-b',
      );
      state.selectRoute(fastestRoute);
      expect(state.selectedRoute.id, 'route-b');
      await tester.pump();
      expect(find.text('Trip timeline'), findsOneWidget);
      expect(
        state.selectedRoute.legs
            .where((leg) => leg.transportMode == 'Walk')
            .map((leg) => leg.distanceMeters),
        [100, 100],
      );
      expect(find.text('Ride 6 stops · 15 min · ₱80.00'), findsOneWidget);
      expect(
        state.selectedRoute.legs
            .singleWhere((leg) => leg.transportMode != 'Walk')
            .endName,
        startsWith('Destination'),
      );
      expect(find.byIcon(Icons.trip_origin), findsOneWidget);

      await state.setPassengerType('Student');
      await _waitForApi(tester, state);
      await tester.pump();
      expect(state.routes.first.id, 'route-b');
      expect(state.routes.first.tags, containsAll({'Optimal', 'Fastest'}));
      expect(
        state.routes.firstWhere((route) => route.id == 'route-d').tags,
        contains('Cheapest'),
      );
      expect(state.selectedRoute.id, 'route-b');
      expect(state.selectedRoute.fareForPassenger('Student'), 10);
    },
  );

  testWidgets('walking is fastest overall when its estimate is shorter', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = await _walkingComparisonState(transitMinutes: 12);
    addTearDown(state.dispose);
    await _pumpWalkingComparison(tester, state);

    final walkingRoute = state.routes.firstWhere(
      (route) => route.legs.every((leg) => leg.transportMode == 'Walk'),
    );
    final transitRoute = state.routes.firstWhere(
      (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(walkingRoute.totalMinutes, lessThan(transitRoute.totalMinutes));
    expect(walkingRoute.tags, contains('Fastest'));
    expect(transitRoute.tags, contains('Fastest transit'));
    expect(state.routes.first.id, walkingRoute.id);
    expect(find.text('Fastest transit'), findsOneWidget);
  });

  testWidgets('transit remains fastest overall when its estimate is shorter', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = await _walkingComparisonState(transitMinutes: 2);
    addTearDown(state.dispose);
    await _pumpWalkingComparison(tester, state);

    final walkingRoute = state.routes.firstWhere(
      (route) => route.legs.every((leg) => leg.transportMode == 'Walk'),
    );
    final transitRoute = state.routes.firstWhere(
      (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(transitRoute.totalMinutes, lessThan(walkingRoute.totalMinutes));
    expect(transitRoute.tags, contains('Fastest'));
    expect(transitRoute.tags, isNot(contains('Fastest transit')));
    expect(walkingRoute.tags, isNot(contains('Fastest')));
    expect(state.routes.first.id, transitRoute.id);
    expect(find.text('Fastest transit'), findsNothing);
  });

  testWidgets('walking alternative is shown without a zero transit fare', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = await _walkingComparisonState(transitMinutes: 12);
    addTearDown(state.dispose);
    await _pumpWalkingComparison(tester, state);

    final walkingRoute = state.routes.firstWhere(
      (route) => route.legs.every((leg) => leg.transportMode == 'Walk'),
    );
    expect(walkingRoute.fareForPassenger('Regular'), isNull);
    expect(walkingRoute.legs.single.fareForPassenger('Regular'), isNull);
    expect(find.text('No transit fare'), findsOneWidget);
    expect(find.textContaining('₱0.00'), findsNothing);
  });

  testWidgets('road fare remains unavailable in route results', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = await _walkingComparisonState(transitMinutes: 12);
    addTearDown(state.dispose);
    await _pumpWalkingComparison(tester, state);

    final transitRoute = state.routes.firstWhere(
      (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(transitRoute.fareForPassenger('Regular'), isNull);
    expect(find.text('Fare unavailable'), findsOneWidget);
    expect(find.textContaining('₱0.00'), findsNothing);
  });

  testWidgets('route leg chips fit a narrow details panel', (tester) async {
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

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 260,
                height: 800,
                child: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(260, 800),
                    textScaler: TextScaler.linear(1.5),
                  ),
                  child: const TripDetailsSheet(docked: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data ?? '').toLowerCase().contains('jeepney'),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tablet trip sheet opens at a useful snap height', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(987, 768);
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
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(home: Scaffold(body: TripDetailsSheet())),
      ),
    );
    await tester.pump();

    final sheet = tester.widget<DraggableScrollableSheet>(
      find.byType(DraggableScrollableSheet),
    );
    expect(sheet.initialChildSize, 0.68);
    expect(sheet.maxChildSize, 0.96);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop planner places trip details below the location form', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 1000);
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

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(
          home: TransitPlannerScreen(showNavigationChrome: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final details = tester.getRect(find.byType(TripDetailsSheet));
    final originField = tester.getRect(
      find.byType(InlineLocationSearchField).first,
    );
    expect(details.left, 0);
    expect(details.width, 400);
    expect(originField.bottom, lessThan(details.top));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _waitForApi(WidgetTester tester, QuickRouteState state) async {
  for (var attempt = 0; state.isApiRouteLoading && attempt < 10; attempt++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<QuickRouteState> _walkingComparisonState({
  required int transitMinutes,
}) async {
  const originLocation = LatLng(14.56, 120.98);
  const destinationLocation = LatLng(14.56168, 120.98);
  final origin = Place(
    id: 'walk-test-origin',
    name: 'Origin',
    area: 'Manila',
    type: PlaceType.stop,
    location: originLocation,
  );
  final destination = Place(
    id: 'walk-test-destination',
    name: 'Destination',
    area: 'Manila',
    type: PlaceType.stop,
    location: destinationLocation,
  );
  final transitOrigin = _transitStop(
    'walk-test-origin-stop',
    'Origin stop',
    latitude: originLocation.latitude,
  );
  final transitDestination = _transitStop(
    'walk-test-destination-stop',
    'Destination stop',
    latitude: destinationLocation.latitude,
  );
  final planner = _FixtureTransitPlanner(
    TransitApiPlan(
      routes: [
        _apiRoute(
          id: 'road-route',
          routeId: 'J-ROAD',
          corridor: 'Test road route',
          minutes: transitMinutes,
          regularFare: null,
          studentFare: null,
          transfers: 0,
          walkingMeters: 0,
          origin: transitOrigin,
          destination: transitDestination,
        ),
      ],
      originStop: transitOrigin,
      destinationStop: transitDestination,
      dataSource: 'Fixture GTFS',
      feedVintage: '2013–2015',
      disclaimer: 'Fixture historical estimate.',
    ),
  );
  final state = QuickRouteState(
    routeGeometryService: FakeRouteGeometryService(),
    gtfsLoader: () async {
      throw const TransitDataException('Fixture feed unavailable.');
    },
    transitPlanner: planner,
    clock: () => DateTime(2026, 6, 1, 6),
  );
  await state.transitDataReady;
  state
    ..setOriginPlace(origin)
    ..setDestinationPlace(destination);
  return state;
}

Future<void> _pumpWalkingComparison(
  WidgetTester tester,
  QuickRouteState state,
) async {
  await tester.pumpWidget(
    QuickRouteScope(
      notifier: state,
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: _RouteResultsForTest(),
            ),
          ),
        ),
      ),
    ),
  );
  await _waitForApi(tester, state);
  await tester.pumpAndSettle();
}

class _RouteResultsForTest extends StatelessWidget {
  const _RouteResultsForTest();

  @override
  Widget build(BuildContext context) =>
      RouteCardList(state: QuickRouteScope.of(context));
}

class _FixtureTransitPlanner extends TransitPlanner {
  _FixtureTransitPlanner(this.plan);

  final TransitApiPlan plan;

  @override
  bool get isConfigured => true;

  @override
  Future<TransitApiPlan> planRoute({
    required LatLng origin,
    required LatLng destination,
    DateTime? departureTime,
    int maxResults = 5,
  }) async => plan;
}

TransitApiPlan _rankingFixturePlan() {
  final origin = _transitStop(
    'origin-stop',
    'Northbound - Origin Station',
    latitude: 14.561,
  );
  final destination = _transitStop(
    'destination-stop',
    'Destination Intersection, Manila',
    latitude: 14.569,
  );
  return TransitApiPlan(
    routes: [
      _apiRoute(
        id: 'route-a',
        routeId: 'J-A',
        corridor: 'España Blvd',
        minutes: 25,
        regularFare: 50,
        studentFare: 40,
        transfers: 1,
        walkingMeters: 200,
        origin: origin,
        destination: destination,
      ),
      _apiRoute(
        id: 'route-a-duplicate',
        routeId: 'J-A',
        corridor: 'España Blvd',
        minutes: 24,
        regularFare: 45,
        studentFare: 35,
        transfers: 0,
        walkingMeters: 100,
        origin: origin,
        destination: destination,
      ),
      _apiRoute(
        id: 'route-b',
        routeId: 'J-B',
        corridor: 'Taft Ave',
        minutes: 15,
        regularFare: 80,
        studentFare: 10,
        transfers: 1,
        walkingMeters: 500,
        origin: origin,
        destination: destination,
      ),
      _apiRoute(
        id: 'route-c',
        routeId: 'J-C',
        corridor: 'Roxas Blvd',
        minutes: 40,
        regularFare: 20,
        studentFare: 40,
        transfers: 2,
        walkingMeters: 400,
        origin: origin,
        destination: destination,
      ),
      _apiRoute(
        id: 'route-d',
        routeId: 'J-D',
        corridor: 'Quezon Ave',
        minutes: 35,
        regularFare: 65,
        studentFare: 5,
        transfers: 0,
        walkingMeters: 100,
        origin: origin,
        destination: destination,
      ),
      _apiRoute(
        id: 'route-unknown',
        routeId: 'J-UNKNOWN',
        corridor: 'Unknown corridor',
        minutes: null,
        regularFare: null,
        studentFare: null,
        transfers: 0,
        walkingMeters: 300,
        origin: origin,
        destination: destination,
      ),
      TransitApiRoute(
        id: 'walk-only-candidate',
        title: 'Walk-only alternative',
        transfers: 0,
        estimatedMinutes: null,
        walkingDistanceMeters: 5000,
        totalFare: 0,
        faresByPassenger: const {
          'regular': 0,
          'student': 0,
          'senior': 0,
          'pwd': 0,
        },
        rides: const [],
      ),
    ],
    originStop: origin,
    destinationStop: destination,
    dataSource: 'Fixture GTFS',
    feedVintage: '2013–2015',
    disclaimer: 'Fixture schedule estimate.',
  );
}

TransitApiRoute _apiRoute({
  required String id,
  required String routeId,
  required String corridor,
  required int? minutes,
  required double? regularFare,
  required double? studentFare,
  required int transfers,
  required int walkingMeters,
  required TransitStop origin,
  required TransitStop destination,
}) {
  final regularFareMap = regularFare == null ? null : {'regular': regularFare};
  final studentFareMap = studentFare == null ? null : {'student': studentFare};
  final fares = <String, double>{...?regularFareMap, ...?studentFareMap};
  final ride = TransitRide(
    route: TransitRoute(
      id: routeId,
      shortName: routeId,
      longName: corridor,
      mode: TransitMode.jeepney,
    ),
    boardingStop: origin,
    alightingStop: destination,
    stopCount: 6,
    estimatedMinutes: minutes,
  );
  return TransitApiRoute(
    id: id,
    title: 'Jeepney $routeId',
    transfers: transfers,
    estimatedMinutes: minutes,
    walkingDistanceMeters: walkingMeters,
    totalFare: regularFare,
    faresByPassenger: fares,
    rides: [ride],
  );
}

TransitStop _transitStop(
  String id,
  String name, {
  double latitude = 14.56,
  double longitude = 120.98,
}) => TransitStop(id: id, name: name, location: LatLng(latitude, longitude));
