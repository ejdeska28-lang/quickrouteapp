import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:quickroute/screens/prototype_screens.dart';
import 'package:quickroute/services/osrm_routing_service.dart';
import 'package:quickroute/services/transit_api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_route_geometry_service.dart';
import 'support/fixture_gtfs_planner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('keeps the available 8 PM LRT-1 trip in route suggestions', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      clock: () => DateTime(2026, 12, 29, 20),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('abad-santos', 14.6306, 120.982))
      ..setDestinationPlace(_place('eac', 14.5824, 120.9863));

    expect(
      state.routes.any(
        (route) => route.legs.any((leg) => leg.transportMode == 'LRT-1'),
      ),
      isTrue,
    );
  });

  test('the legacy LRT preference includes both Manila LRT lines', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    await state.setPreferredTransport('LRT');

    expect(state.preferredTransportModes, {'LRT-1', 'LRT-2'});
  });

  testWidgets(
    'uses API when local GTFS cannot load and shows unavailable estimates',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(_unknownFarePlan()), 200),
        ),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      await tester.pumpWidget(
        QuickRouteScope(
          notifier: state,
          child: const MaterialApp(
            home: Scaffold(body: TripDetailsSheet(docked: true)),
          ),
        ),
      );

      state
        ..setOriginPlace(_place('origin', 14.5664, 120.98))
        ..setDestinationPlace(_place('destination', 14.57, 120.98));
      await _waitForApi(state);
      await tester.pump();

      expect(state.routeSource, 'Backend API');
      expect(state.routes, hasLength(2));
      expect(
        state.routes.any((route) => route.legs.single.transportMode == 'Walk'),
        isTrue,
      );
      final transitRoute = state.routes.firstWhere(
        (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
      );
      expect(transitRoute.durationAvailable, isFalse);
      expect(transitRoute.fareForPassenger('Regular'), isNull);
      expect(
        transitRoute.fareRange?.note,
        'Distance unavailable: configure OSRM to estimate this road fare.',
      );
      expect(find.text('Route source: Backend API'), findsOneWidget);

      state.selectRoute(transitRoute);
      await tester.pump();

      expect(find.textContaining('Duration unavailable'), findsWidgets);
      expect(find.textContaining('Fare unavailable'), findsWidgets);
      expect(
        find.textContaining('configure OSRM to estimate this road fare'),
        findsWidgets,
      );
      expect(find.text('0 min'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());

      await tester.pumpWidget(
        MaterialApp(
          home: RouteDetailsScreen(
            origin: 'origin',
            destination: 'destination',
            route: state.selectedRoute,
          ),
        ),
      );
      expect(find.text('Unavailable'), findsNWidgets(2));
      expect(find.textContaining('Fare unavailable'), findsOneWidget);
      expect(find.textContaining('₱0.00'), findsNothing);
      expect(find.textContaining('Walking'), findsNothing);
    },
  );

  testWidgets('shows backend road fare ranges as estimated and provisional', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: () async {
        throw const TransitDataException('Fixture feed unavailable.');
      },
      transitPlanner: _apiClient(
        (_) async => http.Response(jsonEncode(_provisionalFarePlan()), 200),
      ),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(
          home: Scaffold(body: TripDetailsSheet(docked: true)),
        ),
      ),
    );

    state
      ..setOriginPlace(_place('origin', 14.5664, 120.98))
      ..setDestinationPlace(_place('destination', 14.57, 120.98));
    await _waitForApi(state);
    await tester.pump();
    await state.setPassengerType('Student');
    await _waitForApi(state);
    await tester.pump();

    final route = state.routes.firstWhere(
      (candidate) => candidate.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(route.fareForPassenger('Regular'), isNull);
    expect(route.fareRange?.status, 'provisional');
    expect(route.fareRange?.minimum, 10);
    expect(route.fareRange?.maximum, 12);
    expect(route.fareRangeForPassenger('Student')?.minimum, 8);
    expect(route.fareRangeForPassenger('Student')?.maximum, 9.6);
    state.selectRoute(route);
    await tester.pump();
    expect(find.textContaining('Lowest estimated fare'), findsOneWidget);
    expect(
      find.textContaining('Estimated · Provisional · Student'),
      findsNWidgets(2),
    );
    expect(find.textContaining('₱8.00–₱9.60'), findsNWidgets(2));

    expect(find.text('Fare basis'), findsOneWidget);
    await tester.tap(find.text('Fare basis'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Candidate schedule assumption.'), findsWidgets);
    expect(find.textContaining('OSRM driving approximation'), findsWidgets);
  });

  test('shows local GTFS routes explicitly when the API fails', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
      transitPlanner: _apiClient(
        (_) async => throw http.ClientException('offline'),
      ),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('origin', 14.56, 120.98))
      ..setDestinationPlace(_place('destination', 14.57, 120.98));
    await _waitForApi(state);

    expect(state.routes, isNotEmpty);
    expect(state.routeSource, 'Local GTFS fallback');
    expect(state.apiRouteNotice, contains('Backend unavailable'));
  });

  testWidgets(
    'empty API results provide a walking alternative and explain why',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final emptyPlan = _unknownFarePlan()..['routes'] = <Object?>[];
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(emptyPlan), 200),
        ),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      await tester.pumpWidget(
        QuickRouteScope(
          notifier: state,
          child: const MaterialApp(
            home: Scaffold(body: TripDetailsSheet(docked: true)),
          ),
        ),
      );

      state
        ..setOriginPlace(_place('origin', 14.5664, 120.98))
        ..setDestinationPlace(_place('destination', 14.57, 120.98));
      await _waitForApi(state);
      await tester.pump();

      expect(state.routeSource, 'Walking only');
      expect(state.routes, hasLength(1));
      expect(state.routes.single.legs.single.transportMode, 'Walk');
      expect(
        find.textContaining('GTFS feed may have incomplete service coverage'),
        findsOneWidget,
      );
      expect(find.text('Walk entire route'), findsOneWidget);
    },
  );

  test('sums API passenger fares from the individual ride quotes', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: () async {
        throw const TransitDataException('Fixture feed unavailable.');
      },
      transitPlanner: _apiClient(
        (_) async => http.Response(jsonEncode(_knownFarePlan()), 200),
      ),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('origin', 14.58, 120.98))
      ..setDestinationPlace(_place('destination', 14.60, 121.0));
    await _waitForApi(state);

    final route = state.routes.firstWhere(
      (candidate) => candidate.legs.any((leg) => leg.transportMode != 'Walk'),
    );
    expect(route.title, 'LRT-1 + Jeepney J1');
    expect(route.fareForPassenger('Regular'), 25);
    expect(route.fareForPassenger('Student'), 20);
    expect(route.legs.map((leg) => leg.fareForPassenger('Regular')), [10, 15]);
    expect(route.legs.map((leg) => leg.fareForPassenger('Student')), [8, 12]);
  });

  test(
    'keeps route fare totals when transfer leg quotes are missing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final plan = <String, Object?>{
        'routes': [
          {
            'id': 'gtfs-transfer-no-leg-fares',
            'title': 'LRT-1 + Jeepney',
            'transfers': 1,
            'estimated_minutes': 30,
            'walking_distance_meters': 150,
            'total_fare': 25.0,
            'fares_by_passenger': {
              'regular': 25.0,
              'student': 20.0,
              'senior': 20.0,
              'pwd': 20.0,
            },
            'legs': [
              {
                'route_id': 'L1',
                'route_name': 'LRT-1',
                'route_long_name': 'LRT-1',
                'mode': 'lrt1',
                'boarding_stop': _stop('A', 'Vito Cruz', 14.58, 120.98),
                'alighting_stop': _stop('X', 'Quirino', 14.59, 120.99),
                'stop_count': 1,
              },
              {
                'route_id': 'J1',
                'route_name': 'J1',
                'route_long_name': 'Jeepney',
                'mode': 'jeepney',
                'boarding_stop': _stop('X', 'Quirino', 14.59, 120.99),
                'alighting_stop': _stop('B', 'Destination', 14.60, 121),
                'stop_count': 1,
              },
            ],
          },
        ],
        'origin_stop': _stop('A', 'Vito Cruz', 14.58, 120.98),
        'destination_stop': _stop('B', 'Destination', 14.60, 121),
        'data_source': 'Sakay.ph / DOTC GTFS',
        'feed_vintage': '2013-2015',
        'estimate_disclaimer': 'Transit schedules and fares are estimates.',
      };
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(),
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(plan), 200),
        ),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      state
        ..setOriginPlace(_place('origin', 14.58, 120.98))
        ..setDestinationPlace(_place('destination', 14.60, 121));
      await _waitForApi(state);

      final route = state.selectedRoute;
      expect(route.fareForPassenger('Regular'), 25);
      expect(route.fareForPassenger('Student'), 20);
      expect(route.fareForPassenger('Senior'), 20);
      expect(route.fareForPassenger('PWD'), 20);
      for (final leg in route.legs.where(
        (leg) => leg.transportMode != 'Walk',
      )) {
        expect(leg.fareForPassenger('Regular'), isNull);
        expect(leg.fareForPassenger('Student'), isNull);
        expect(leg.fareForPassenger('Senior'), isNull);
        expect(leg.fareForPassenger('PWD'), isNull);
      }
    },
  );

  test('rejects places outside the GTFS stop coverage', () async {
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      transitPlanner: _apiClient((_) async {
        requests++;
        return http.Response(jsonEncode(_unknownFarePlan()), 200);
      }),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('outside', 14.6, 121.1))
      ..setDestinationPlace(_place('destination', 14.57, 120.98));

    expect(state.routes, hasLength(1));
    expect(state.routes.single.legs.single.transportMode, 'Walk');
    expect(state.routeSource, 'Walking only');
    expect(
      state.apiRouteNotice,
      contains('outside the supported transit area'),
    );
    expect(requests, 0);
  });

  test(
    'OSRM replaces backend walking estimates and repeated loads stay stable',
    () async {
      SharedPreferences.setMockInitialValues({});
      final geometry = FakeRouteGeometryService(
        distanceMeters: 100,
        durationSeconds: 30,
      );
      final state = QuickRouteState(
        routeGeometryService: geometry,
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(_timedPlan()), 200),
        ),
        clock: () => DateTime(2026, 6, 1, 8),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      state
        ..setOriginPlace(_place('origin', 14.56, 120.98))
        ..setDestinationPlace(_place('destination', 14.60, 121.0));
      await _waitForApi(state);
      await _waitForRouteGeometry(state);

      expect(state.selectedRoute.durationBreakdownMinutes, 15);
      expect(state.selectedRoute.totalMinutes, 15);
      expect(state.selectedRoute.walkingMinutes, 2);
      expect(state.selectedRoute.ridingMinutes, 10);
      expect(state.selectedRoute.initialWaitingMinutes, 3);
      expect(state.selectedRoute.arrivalTime, DateTime(2026, 6, 1, 8, 15));
      expect(state.selectedRoute.walkingDistance, 200);

      state.selectRoute(state.selectedRoute);
      await _waitForRouteGeometry(state);
      expect(state.selectedRoute.totalMinutes, 15);
      expect(state.selectedRoute.arrivalTime, DateTime(2026, 6, 1, 8, 15));
    },
  );

  test(
    'keeps missing transit geometry unavailable while routing walks',
    () async {
      SharedPreferences.setMockInitialValues({});
      final geometry = FakeRouteGeometryService();
      final plan = _timedPlan();
      final route =
          (plan['routes'] as List<Object?>).single as Map<String, Object?>;
      final ride =
          (route['legs'] as List<Object?>).single as Map<String, Object?>;
      ride['stops'] = [
        _stop('A', 'North Terminal', 14.56, 120.981),
        _stop('M', 'Central Market', 14.57, 120.985),
        _stop('X', 'Central Station', 14.58, 120.99),
      ];
      final state = QuickRouteState(
        routeGeometryService: geometry,
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(plan), 200),
        ),
        clock: () => DateTime(2026, 6, 1, 8),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      state
        ..setOriginPlace(_place('origin', 14.56, 120.98))
        ..setDestinationPlace(_place('destination', 14.60, 121.0));
      await _waitForApi(state);
      await _waitForRouteGeometry(state);

      final transitLeg = state.selectedRoute.legs.singleWhere(
        (leg) => leg.transportMode == 'Jeepney',
      );
      expect(geometry.profiles, [OsrmProfile.walking, OsrmProfile.walking]);
      expect(geometry.waypointLists, [[], []]);
      expect(transitLeg.geometryIsRoutedApproximation, isFalse);
      expect(transitLeg.geometryIsApproximate, isTrue);
      expect(
        transitLeg.intermediateStops.map((stop) => stop.location),
        contains(const LatLng(14.57, 120.985)),
      );
    },
  );

  test(
    'late-night road rides preserve unknown wait and calculated arrival',
    () async {
      SharedPreferences.setMockInitialValues({});

      final plan = _timedPlan();
      final route = Map<String, Object?>.from(
        (plan['routes'] as List).single as Map,
      );
      route['estimated_minutes'] = 14;
      final rides = (route['legs'] as List)
          .map((ride) => Map<String, Object?>.from(ride as Map))
          .toList();
      final ride = Map<String, Object?>.from(rides.single as Map);
      ride
        ..['wait_minutes'] = null
        ..['service_status'] = 'late_night_unconfirmed';
      rides[0] = ride;
      route['legs'] = rides;
      plan['routes'] = [route];
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(durationSeconds: 120),
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async => http.Response(jsonEncode(plan), 200),
        ),
        clock: () => DateTime(2026, 6, 1, 23, 55),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;
      state
        ..setOriginPlace(_place('origin', 14.56, 120.98))
        ..setDestinationPlace(_place('destination', 14.60, 121.0));
      await _waitForApi(state);
      await _waitForRouteGeometry(state);

      expect(state.selectedRoute.hasUnconfirmedLateNightService, isTrue);
      expect(
        state.selectedRoute.legs
            .singleWhere((leg) => leg.transportMode != 'Walk')
            .waitMinutes,
        isNull,
      );
      expect(state.selectedRoute.totalMinutes, 14);
      expect(state.selectedRoute.arrivalTime, DateTime(2026, 6, 2, 0, 9));
    },
  );

  test('failed OSRM keeps backend walking estimates in route totals', () async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(
        failureMessage: 'Service unavailable',
      ),
      gtfsLoader: () async {
        throw const TransitDataException('Fixture feed unavailable.');
      },
      transitPlanner: _apiClient(
        (_) async => http.Response(jsonEncode(_timedPlan()), 200),
      ),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('origin', 14.56, 120.98))
      ..setDestinationPlace(_place('destination', 14.60, 121.0));
    await _waitForApi(state);
    await _waitForRouteGeometry(state);

    expect(state.selectedRoute.totalMinutes, 17);
    expect(state.selectedRoute.durationBreakdownMinutes, 17);
    expect(state.selectedRoute.walkingMinutes, 4);
    expect(state.selectedRoute.initialWaitingMinutes, 3);
    expect(state.selectedRoute.arrivalTime, DateTime(2026, 6, 1, 8, 17));
  });

  test(
    'transfer route totals show initial and transfer waits separately',
    () async {
      SharedPreferences.setMockInitialValues({});
      final state = QuickRouteState(
        routeGeometryService: FakeRouteGeometryService(
          failureMessage: 'Service unavailable',
        ),
        gtfsLoader: () async {
          throw const TransitDataException('Fixture feed unavailable.');
        },
        transitPlanner: _apiClient(
          (_) async =>
              http.Response(jsonEncode(_timedPlan(includeTransfer: true)), 200),
        ),
        clock: () => DateTime(2026, 6, 1, 8),
      );
      addTearDown(state.dispose);
      await state.transitDataReady;

      state
        ..setOriginPlace(_place('origin', 14.56, 120.98))
        ..setDestinationPlace(_place('destination', 14.60, 121.0));
      await _waitForApi(state);
      await _waitForRouteGeometry(state);

      final route = state.selectedRoute;
      expect(route.walkingMinutes, 4);
      expect(route.ridingMinutes, 18);
      expect(route.initialWaitingMinutes, 3);
      expect(route.transferWaitingMinutes, 4);
      expect(route.durationBreakdownMinutes, 29);
      expect(route.totalMinutes, 29);
      expect(route.arrivalTime, DateTime(2026, 6, 1, 8, 29));
      expect(
        route.steps.map((step) => step.title),
        containsAll(['Wait to board Jeepney', 'Wait to transfer to Bus']),
      );
    },
  );

  test('maps backend walking transfers as explicit walking legs', () async {
    SharedPreferences.setMockInitialValues({});
    final plan = _timedPlan(includeTransfer: true);
    final route = (plan['routes'] as List).single as Map<String, Object?>;
    final rides = (route['legs'] as List)
        .map((ride) => Map<String, Object?>.from(ride as Map))
        .toList();
    rides[1]['boarding_stop'] = _stop(
      'X2',
      'Nearby stop',
      14.581,
      120.99,
    );
    route
      ..['legs'] = rides
      ..['walking_distance_meters'] = 411
      ..['transfer_walking_distance_meters'] = 111
      ..['estimated_minutes'] = 31
      ..['transfer_walks'] = [
        {
          'after_ride_index': 0,
          'from_stop': _stop(
            'X',
            'Central Station',
            14.58,
            120.99,
          ),
          'to_stop': _stop('X2', 'Nearby stop', 14.581, 120.99),
          'distance_meters': 111,
          'estimated_minutes': 2,
        },
      ];
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(
        failureMessage: 'Service unavailable',
      ),
      gtfsLoader: () async {
        throw const TransitDataException('Fixture feed unavailable.');
      },
      transitPlanner: _apiClient(
        (_) async => http.Response(jsonEncode(plan), 200),
      ),
      clock: () => DateTime(2026, 6, 1, 8),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;

    state
      ..setOriginPlace(_place('origin', 14.56, 120.98))
      ..setDestinationPlace(_place('destination', 14.60, 121));
    await _waitForApi(state);
    await _waitForRouteGeometry(state);

    final routeOption = state.selectedRoute;
    expect(
      routeOption.legs.map((leg) => leg.transportMode),
      ['Walk', 'Jeepney', 'Walk', 'Bus', 'Walk'],
    );
    expect(routeOption.walkingDistance, 411);
    expect(routeOption.walkingMinutes, 6);
    expect(routeOption.durationBreakdownMinutes, 31);
    expect(routeOption.totalMinutes, 31);
  });
}

TransitPlanner _apiClient(
  Future<http.Response> Function(http.Request) handler,
) => TransitPlanner(
  client: MockClient(handler),
  baseUri: Uri.parse('https://api.example.com'),
);

Place _place(String id, double latitude, double longitude) => Place(
  id: id,
  name: id == 'outside' ? 'Outside area' : id,
  area: 'Manila',
  type: PlaceType.stop,
  location: LatLng(latitude, longitude),
);

Map<String, Object?> _unknownFarePlan() => {
  'routes': [
    {
      'id': 'gtfs-1',
      'title': 'Jeepney J1',
      'transfers': 0,
      'estimated_minutes': null,
      'walking_distance_meters': 0,
      'total_fare': null,
      'fares_by_passenger': {
        'regular': null,
        'student': null,
        'senior': null,
        'pwd': null,
      },
      'fare_range': {
        'currency': 'PHP',
        'minimum': null,
        'maximum': null,
        'status': 'unavailable',
        'availability_reasons': ['distance_unavailable_or_invalid'],
        'fare_basis': {'passenger': 'regular'},
        'distance_source': 'unavailable',
        'distance_status': 'missing_configuration',
        'note':
            'Distance unavailable: configure OSRM to estimate this road fare.',
      },
      'legs': [
        {
          'route_id': 'J1',
          'route_name': 'J1',
          'route_long_name': 'Jeepney line',
          'mode': 'jeepney',
          'boarding_stop': _stop('A', 'North Terminal', 14.56, 120.98),
          'alighting_stop': _stop('B', 'South Terminal', 14.57, 120.98),
          'stop_count': 1,
          'fare_quote': {
            'fares_by_passenger': {
              'regular': null,
              'student': null,
              'senior': null,
              'pwd': null,
            },
            'fare_range': {
              'currency': 'PHP',
              'minimum': null,
              'maximum': null,
              'status': 'unavailable',
              'availability_reasons': ['distance_unavailable_or_invalid'],
              'fare_basis': {'passenger': 'regular'},
              'distance_source': 'unavailable',
              'distance_status': 'missing_configuration',
              'note': 'Distance unavailable: configure OSRM to estimate this road fare.',
            },
            'source': null,
            'effective_date': null,
            'note': null,
          },
        },
      ],
    },
  ],
  'origin_stop': _stop('A', 'North Terminal', 14.56, 120.98),
  'destination_stop': _stop('B', 'South Terminal', 14.57, 120.98),
  'data_source': 'Sakay.ph / DOTC GTFS',
  'feed_vintage': '2013-2015',
  'estimate_disclaimer': 'Transit schedules and fares are estimates.',
};

Map<String, Object?> _provisionalFarePlan() {
  final plan = _unknownFarePlan();
  final routes = plan['routes'] as List<Object?>;
  final route = routes.single as Map<String, Object?>;
  final range = <String, Object?>{
    'currency': 'PHP',
    'minimum': 15.0,
    'maximum': 18.0,
    'status': 'provisional',
    'availability_reasons': <String>[],
    'fare_basis': {
      'passenger': 'regular',
      'discounts_included': false,
      'discounted_ranges': {
        'student': {'minimum': 12.0, 'maximum': 14.4},
        'senior': {'minimum': 12.0, 'maximum': 14.4},
        'pwd': {'minimum': 12.0, 'maximum': 14.4},
      },
      'scenario_schedules': [
        {
          'id': 'ordinary_pub',
          'source_document': 'fixture candidate schedule',
          'effective_date': '2026-09-28',
          'applicable_area': 'Metro Manila',
          'verification_status': 'current_applicability_unverified',
        },
      ],
    },
    'distance_source': 'osrm_driving_approximation',
    'distance_status': 'available',
    'fractional_distance_method': 'whole_kilometer_scenario_bracket',
    'assumptions': ['Candidate schedule assumption.'],
    'note': 'Provisional estimated range only.',
  };
  route['fare_range'] = range;
  final legs = route['legs'] as List<Object?>;
  final leg = legs.single as Map<String, Object?>;
  final fareQuote = leg['fare_quote'] as Map<String, Object?>;
  fareQuote['fare_range'] = range;
  final fareBasis = range['fare_basis'] as Map<String, Object?>;
  routes.add({
    ...route,
    'id': 'gtfs-low-range',
    'title': 'Lower provisional fare route',
    'fare_range': {
      ...range,
      'minimum': 10.0,
      'maximum': 12.0,
      'fare_basis': {
        ...fareBasis,
        'discounted_ranges': {
          'student': {'minimum': 8.0, 'maximum': 9.6},
          'senior': {'minimum': 8.0, 'maximum': 9.6},
          'pwd': {'minimum': 8.0, 'maximum': 9.6},
        },
      },
    },
    'legs': [
      {
        ...leg,
        'route_id': 'J2',
        'route_name': 'J2',
        'route_long_name': 'Lower range jeepney',
        'fare_quote': {
          ...fareQuote,
          'fare_range': {
            ...range,
            'minimum': 10.0,
            'maximum': 12.0,
            'fare_basis': {
              ...fareBasis,
              'discounted_ranges': {
                'student': {'minimum': 8.0, 'maximum': 9.6},
                'senior': {'minimum': 8.0, 'maximum': 9.6},
                'pwd': {'minimum': 8.0, 'maximum': 9.6},
              },
            },
          },
        },
      },
    ],
  });
  return plan;
}

Map<String, Object?> _timedPlan({bool includeTransfer = false}) {
  final firstRide =
      _fareLeg(
          routeId: 'J1',
          mode: 'jeepney',
          routeName: 'J1',
          boarding: _stop('A', 'North Terminal', 14.56, 120.981),
          alighting: _stop('X', 'Central Station', 14.58, 120.99),
          fares: {'regular': 12.0, 'student': 9.6, 'senior': 9.6, 'pwd': 9.6},
        )
        ..['estimated_minutes'] = 10
        ..['wait_minutes'] = 3;
  final rides = <Map<String, Object>>[firstRide];
  if (includeTransfer) {
    rides.add(
      _fareLeg(
          routeId: 'B1',
          mode: 'bus',
          routeName: 'B1',
          boarding: _stop('X', 'Central Station', 14.58, 120.99),
          alighting: _stop('B', 'South Terminal', 14.60, 120.999),
          fares: {
            'regular': 15.0,
            'student': 12.0,
            'senior': 12.0,
            'pwd': 12.0,
          },
        )
        ..['estimated_minutes'] = 8
        ..['wait_minutes'] = 4,
    );
  }
  final totalFare = includeTransfer ? 27.0 : 12.0;
  return {
    'routes': [
      {
        'id': includeTransfer ? 'gtfs-transfer' : 'gtfs-direct',
        'title': includeTransfer ? 'Jeepney + Bus' : 'Jeepney J1',
        'transfers': includeTransfer ? 1 : 0,
        'estimated_minutes': includeTransfer ? 29 : 17,
        'walking_distance_meters': 300,
        'access_walking_distance_meters': 150,
        'egress_walking_distance_meters': 150,
        'total_fare': totalFare,
        'fares_by_passenger': {
          'regular': totalFare,
          'student': includeTransfer ? 21.6 : 9.6,
          'senior': includeTransfer ? 21.6 : 9.6,
          'pwd': includeTransfer ? 21.6 : 9.6,
        },
        'fare_range': {
          'currency': 'PHP',
          'minimum': null,
          'maximum': null,
          'status': 'unavailable',
          'availability_reasons': ['distance_unavailable_or_invalid'],
          'fare_basis': {'passenger': 'regular'},
          'distance_source': 'unavailable',
          'distance_status': 'missing_configuration',
          'note': 'Distance unavailable: configure OSRM to estimate this road fare.',
        },
        'legs': rides,
      },
    ],
    'origin_stop': _stop('A', 'North Terminal', 14.56, 120.981),
    'destination_stop': _stop('B', 'South Terminal', 14.60, 120.999),
    'data_source': 'test feed',
    'feed_vintage': 'test',
    'estimate_disclaimer': 'Test estimate.',
  };
}

Map<String, Object?> _knownFarePlan() => {
  'routes': [
    {
      'id': 'gtfs-transfer',
      'title': 'LRT-1 + Jeepney',
      'transfers': 1,
      'estimated_minutes': null,
      'walking_distance_meters': 150,
      'total_fare': 25.0,
      'fares_by_passenger': {
        'regular': 25.0,
        'student': 20.0,
        'senior': 20.0,
        'pwd': 20.0,
      },
      'legs': [
        _fareLeg(
          routeId: 'L1',
          mode: 'lrt1',
          routeName: 'LRT-1',
          boarding: _stop('A', 'Vito Cruz', 14.58, 120.98),
          alighting: _stop('X', 'Quirino', 14.59, 120.99),
          fares: {'regular': 10.0, 'student': 8.0, 'senior': 8.0, 'pwd': 8.0},
        ),
        _fareLeg(
          routeId: 'J1',
          mode: 'jeepney',
          routeName: 'J1',
          boarding: _stop('X', 'Quirino', 14.59, 120.99),
          alighting: _stop('B', 'Destination', 14.60, 121.0),
          fares: {
            'regular': 15.0,
            'student': 12.0,
            'senior': 12.0,
            'pwd': 12.0,
          },
        ),
      ],
    },
  ],
  'origin_stop': _stop('A', 'Vito Cruz', 14.58, 120.98),
  'destination_stop': _stop('B', 'Destination', 14.60, 121.0),
  'data_source': 'Sakay.ph / DOTC GTFS',
  'feed_vintage': '2013-2015',
  'estimate_disclaimer': 'Transit schedules and fares are estimates.',
};

Map<String, Object> _fareLeg({
  required String routeId,
  required String mode,
  required String routeName,
  required Map<String, Object?> boarding,
  required Map<String, Object?> alighting,
  required Map<String, double> fares,
}) => {
  'route_id': routeId,
  'route_name': routeName,
  'route_long_name': routeName,
  'mode': mode,
  'boarding_stop': boarding,
  'alighting_stop': alighting,
  'stop_count': 1,
  'fare_quote': {
    'fares_by_passenger': fares,
    'source': 'fixture source',
    'effective_date': '2026-01-01',
    'note': 'Fixture estimate.',
  },
};

Map<String, Object> _stop(
  String id,
  String name,
  double latitude,
  double longitude,
) => {'id': id, 'name': name, 'latitude': latitude, 'longitude': longitude};

Future<void> _waitForApi(QuickRouteState state) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (!state.isApiRouteLoading) return;
    await Future<void>.value();
  }
  fail('Transit API request did not complete.');
}

Future<void> _waitForRouteGeometry(QuickRouteState state) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (!state.isRouteGeometryLoading) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Route geometry request did not complete.');
}
