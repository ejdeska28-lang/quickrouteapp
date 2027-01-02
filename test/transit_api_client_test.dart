import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/services/transit_api_client.dart';

void main() {
  test('parses ordered stops and unconfirmed late-night service status', () {
    final ride = TransitRide.fromJson({
      'route_id': 'J1',
      'route_name': 'J1',
      'route_long_name': 'Taft - Baclaran',
      'mode': 'jeepney',
      'boarding_stop': _stop('A', 'Taft Avenue, Manila'),
      'alighting_stop': _stop('C', 'Baclaran'),
      'stops': [
        _stop('A', 'Taft Avenue, Manila'),
        _stop('B', 'Quirino'),
        _stop('C', 'Baclaran'),
      ],
      'stop_count': 2,
      'service_status': 'late_night_unconfirmed',
      'estimated_minutes': 12,
      'wait_minutes': null,
    });

    expect(ride.route.shortName, 'J1');
    expect(ride.stops.map((stop) => stop.id), ['A', 'B', 'C']);
    expect(ride.serviceStatus, 'late_night_unconfirmed');
    expect(ride.waitMinutes, isNull);
  });

  test('posts coordinates and parses the backend plan response', () async {
    var postedBody = <String, Object>{};
    final client = TransitPlanner(
      client: MockClient((request) async {
        expect(request.url.path, '/plan');
        postedBody = Map<String, Object>.from(jsonDecode(request.body) as Map);
        return http.Response(
          jsonEncode({
            'routes': [
              {
                'id': 'gtfs-1',
                'title': 'lrt1 LRT 1',
                'transfers': 0,
                'estimated_minutes': 25,
                'walking_distance_meters': 0,
                'fare_range': _availableFareRange(),
                'total_fare': 19.0,
                'fares_by_passenger': {
                  'regular': 19.0,
                  'student': 9.5,
                  'senior': 9.5,
                  'pwd': 9.5,
                },
                'legs': [
                  {
                    'route_id': 'R1',
                    'route_name': 'LRT 1',
                    'route_long_name': 'Baclaran - Roosevelt',
                    'mode': 'lrt1',
                    'boarding_stop': _stop('A', 'Vito Cruz'),
                    'alighting_stop': _stop('B', 'Pedro Gil'),
                    'stop_count': 2,
                    'estimated_minutes': 20,
                    'wait_minutes': 5,
                    'geometry': null,
                    'geometry_source': 'unavailable',
                    'fare_quote': {
                      'fares_by_passenger': {
                        'regular': 19.0,
                        'student': 9.5,
                        'senior': 9.5,
                        'pwd': 9.5,
                      },
                      'fare_range': _availableFareRange(),
                      'source': 'fixture fare source',
                      'effective_date': '2026-09-28',
                      'note': 'Fixture estimate.',
                    },
                  },
                ],
              },
            ],
            'origin_stop': _stop('A', 'Vito Cruz'),
            'destination_stop': _stop('B', 'Pedro Gil'),
            'data_source': 'Sakay.ph / DOTC GTFS',
            'feed_vintage': '2013-2015',
            'estimate_disclaimer': 'Transit schedules and fares are estimates.',
          }),
          200,
        );
      }),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(client.close);

    final plan = await client.planRoute(
      origin: const LatLng(14.5636, 120.995),
      destination: const LatLng(14.5763, 120.988),
      departureTime: DateTime(2026, 2, 2, 7),
    );

    expect(postedBody['origin'], {'latitude': 14.5636, 'longitude': 120.995});
    expect(postedBody['destination'], {
      'latitude': 14.5763,
      'longitude': 120.988,
    });
    expect(postedBody['departure_time'], '2026-02-02T07:00:00.000');
    expect(plan.feedVintage, '2013-2015');
    expect(plan.routes.single.estimatedMinutes, 25);
    expect(plan.routes.single.fareRange?.status, 'provisional');
    expect(plan.routes.single.fareRange?.minimum, 15);
    expect(plan.routes.single.fareRange?.maximum, 18);
    expect(
      plan.routes.single.fareRange?.fareBasis['scenario_schedules'],
      isA<List>(),
    );
    expect(
      plan.routes.single.fareRange?.fractionalDistanceMethod,
      'whole_kilometer_scenario_bracket',
    );
    expect(plan.routes.single.rides.single.route.mode, TransitMode.lrt1);
    expect(plan.routes.single.rides.single.estimatedMinutes, 20);
    expect(plan.routes.single.rides.single.waitMinutes, 5);
    expect(plan.routes.single.rides.single.geometry, isNull);
    expect(plan.routes.single.rides.single.geometryIsApproximate, isTrue);
    expect(
      plan.routes.single.rides.single.fareQuote?.faresByPassenger['regular'],
      19,
    );
    expect(
      plan.routes.single.rides.single.fareQuote?.source,
      'fixture fare source',
    );
    expect(
      plan.routes.single.rides.single.fareQuote?.fareRange?.distanceSource,
      'osrm_driving_approximation',
    );
  });

  test(
    'parses unavailable ranges and tolerates legacy routes without them',
    () {
      final unavailable = TransitApiRoute.fromJson({
        'id': 'gtfs-unavailable',
        'title': 'Bus',
        'transfers': 0,
        'estimated_minutes': 10,
        'walking_distance_meters': 0,
        'total_fare': null,
        'fares_by_passenger': {'regular': null},
        'fare_range': {
          'currency': 'PHP',
          'minimum': null,
          'maximum': null,
          'status': 'unavailable',
          'availability_reasons': ['distance_unavailable_or_invalid'],
          'fare_basis': {'passenger': 'regular'},
          'distance_source': 'unavailable',
          'distance_status': 'missing_configuration',
          'note': 'Configure OSRM for an estimated distance.',
        },
        'legs': [],
      });
      final legacy = TransitApiRoute.fromJson({
        'id': 'gtfs-legacy',
        'title': 'Bus',
        'transfers': 0,
        'estimated_minutes': 10,
        'walking_distance_meters': 0,
        'total_fare': 12,
        'fares_by_passenger': {'regular': 12},
        'legs': [],
      });

      expect(unavailable.fareRange?.status, 'unavailable');
      expect(unavailable.fareRange?.minimum, isNull);
      expect(unavailable.fareRange?.availabilityReasons, [
        'distance_unavailable_or_invalid',
      ]);
      expect(unavailable.fareRange?.distanceStatus, 'missing_configuration');
      expect(
        unavailable.fareRange?.note,
        'Configure OSRM for an estimated distance.',
      );
      expect(legacy.fareRange, isNull);
      expect(legacy.totalFare, 12);
    },
  );

  test('parses explicit walking transfers between rides', () {
    final route = TransitApiRoute.fromJson({
      'id': 'gtfs-transfer-walk',
      'title': 'Jeepney + Bus',
      'transfers': 1,
      'estimated_minutes': 32,
      'walking_distance_meters': 111,
      'access_walking_distance_meters': 0,
      'egress_walking_distance_meters': 0,
      'transfer_walking_distance_meters': 111,
      'transfer_walks': [
        {
          'after_ride_index': 0,
          'from_stop': _stop(
            'X1',
            'First stop',
            latitude: 14.59,
            longitude: 120.99,
          ),
          'to_stop': _stop(
            'X2',
            'Nearby stop',
            latitude: 14.591,
            longitude: 120.99,
          ),
          'distance_meters': 111,
          'estimated_minutes': 2,
        },
      ],
      'total_fare': null,
      'fares_by_passenger': {'regular': null},
      'legs': [
        for (final id in ['J1', 'B1'])
          {
            'route_id': id,
            'route_name': id,
            'route_long_name': 'Fixture route',
            'mode': id == 'J1' ? 'jeepney' : 'bus',
            'boarding_stop': _stop('X1', 'First stop'),
            'alighting_stop': _stop('X2', 'Nearby stop'),
            'stop_count': 1,
            'estimated_minutes': 10,
            'wait_minutes': 5,
            'geometry': null,
            'geometry_source': 'unavailable',
          },
      ],
    });

    expect(route.transferWalkingDistanceMeters, 111);
    expect(route.transferWalks, hasLength(1));
    expect(route.transferWalks.single.afterRideIndex, 0);
    expect(route.transferWalks.single.fromStop.id, 'X1');
    expect(route.transferWalks.single.toStop.id, 'X2');
    expect(route.walkingDistanceMeters, 111);
  });

  test('rejects invalid route coordinates before making a request', () async {
    var requestCount = 0;
    final client = TransitPlanner(
      client: MockClient((_) async {
        requestCount++;
        return http.Response('{}', 200);
      }),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(client.close);

    await expectLater(
      client.planRoute(
        origin: const LatLng(91, 120),
        destination: const LatLng(14.57, 120.98),
      ),
      throwsArgumentError,
    );
    expect(requestCount, 0);
  });

  test('maps backend errors and network failures to safe messages', () async {
    final failingClient = TransitPlanner(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'code': 'invalid_request'},
          }),
          422,
        ),
      ),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(failingClient.close);

    await expectLater(
      failingClient.planRoute(
        origin: const LatLng(14.58, 120.98),
        destination: const LatLng(14.60, 121),
      ),
      throwsA(
        isA<TransitApiException>().having(
          (error) => error.message,
          'message',
          'The trip request is invalid. Check the selected places.',
        ),
      ),
    );

    final networkClient = TransitPlanner(
      client: MockClient(
        (_) async => throw http.ClientException('internal detail'),
      ),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(networkClient.close);

    await expectLater(
      networkClient.planRoute(
        origin: const LatLng(14.58, 120.98),
        destination: const LatLng(14.60, 121),
      ),
      throwsA(
        isA<TransitApiException>().having(
          (error) => error.message,
          'message',
          'Could not connect to the transit service. Check that the backend is running and CORS allows this web app.',
        ),
      ),
    );
  });

  test('maps slow backend responses to timeout exceptions', () async {
    final client = TransitPlanner(
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return http.Response('{}', 200);
      }),
      baseUri: Uri.parse('https://api.example.com'),
      requestTimeout: const Duration(milliseconds: 10),
    );
    addTearDown(client.close);

    await expectLater(
      client.planRoute(
        origin: const LatLng(14.58, 120.98),
        destination: const LatLng(14.60, 121),
      ),
      throwsA(
        isA<TransitApiException>().having(
          (error) => error.message,
          'message',
          'The transit API request timed out.',
        ),
      ),
    );
  });

  test('exposes unsupported transit coverage as a distinct error', () async {
    final client = TransitPlanner(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {
              'code': 'outside_supported_area',
              'message': 'Origin is outside the supported transit area. Choose a location within 1000 metres of a GTFS stop.',
            },
          }),
          422,
        ),
      ),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(client.close);

    await expectLater(
      client.planRoute(
        origin: const LatLng(14.58, 120.98),
        destination: const LatLng(14.60, 121),
      ),
      throwsA(
        isA<TransitApiUnsupportedAreaException>().having(
          (error) => error.message,
          'message',
          contains('outside the supported transit area'),
        ),
      ),
    );
  });

  test('rejects invalid response fares and modes', () async {
    final client = TransitPlanner(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'routes': [
              {
                'id': 'bad',
                'title': 'Bad',
                'transfers': 0,
                'estimated_minutes': null,
                'walking_distance_meters': 0,
                'total_fare': 'unknown',
                'fares_by_passenger': <String, Object>{},
                'legs': <Object>[],
              },
            ],
            'origin_stop': _stop('A', 'Origin'),
            'destination_stop': _stop('B', 'Destination'),
            'data_source': 'Sakay',
            'feed_vintage': '2013-2015',
            'estimate_disclaimer': 'Estimate',
          }),
          200,
        ),
      ),
      baseUri: Uri.parse('https://api.example.com'),
    );
    addTearDown(client.close);

    await expectLater(
      client.planRoute(
        origin: const LatLng(14.58, 120.98),
        destination: const LatLng(14.60, 121),
      ),
      throwsA(isA<TransitApiException>()),
    );
  });
}

Map<String, Object?> _availableFareRange() => {
  'currency': 'PHP',
  'minimum': 15.0,
  'maximum': 18.0,
  'status': 'provisional',
  'availability_reasons': <String>[],
  'fare_basis': {
    'passenger': 'regular',
    'discounts_included': false,
    'scenario_schedules': [
      {
        'id': 'ordinary_pub',
        'source_document': 'fixture schedule',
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

Map<String, Object> _stop(
  String id,
  String name, {
  double latitude = 14.58,
  double longitude = 120.98,
}) => {'id': id, 'name': name, 'latitude': latitude, 'longitude': longitude};
