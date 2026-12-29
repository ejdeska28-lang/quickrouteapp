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
      expect(state.routes.last.legs.single.transportMode, 'Walk');
      expect(state.selectedRoute.durationAvailable, isFalse);
      expect(state.selectedRoute.fareForPassenger('Regular'), isNull);
      expect(find.text('Route source: Backend API'), findsOneWidget);
      expect(find.text('Duration unavailable'), findsOneWidget);
      expect(find.text('Fare unavailable'), findsOneWidget);

      state.selectRoute(state.selectedRoute);
      await tester.pump();

      expect(find.textContaining('Duration unavailable'), findsWidgets);
      expect(find.textContaining('Fare unavailable'), findsWidgets);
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

    final route = state.selectedRoute;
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
