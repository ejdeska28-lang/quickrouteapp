import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quickroute/services/transit_api_client.dart';

void main() {
  test('loads all stops across bounded API pages', () async {
    final requests = <Uri>[];
    final client = TransitPlanner(
      client: MockClient((request) async {
        requests.add(request.url);
        final offset = int.parse(request.url.queryParameters['offset']!);
        final stops = offset == 0
            ? [_stop('A', 'Origin'), _stop('B', 'Destination')]
            : <Map<String, Object>>[];
        return http.Response(jsonEncode(stops), 200);
      }),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(client.close);

    final stops = await client.loadStops(pageSize: 2);

    expect(stops.map((stop) => stop.id), ['A', 'B']);
    expect(requests, hasLength(2));
    expect(requests.last.queryParameters['offset'], '2');
  });

  test('rejects invalid coordinates from the API', () async {
    final client = TransitPlanner(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode([_stop('A', 'Invalid', latitude: 91)]),
          200,
        ),
      ),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(client.close);

    await expectLater(client.loadStops(), throwsA(isA<FormatException>()));
  });

  test('validates search and route inputs before making requests', () async {
    var requestCount = 0;
    final client = TransitPlanner(
      client: MockClient((_) async {
        requestCount++;
        return http.Response('[]', 200);
      }),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(client.close);

    await expectLater(client.loadStops(query: 'x' * 101), throwsArgumentError);
    await expectLater(
      client.planRoute(originStopId: ' ', destinationStopId: 'B'),
      throwsArgumentError,
    );
    await expectLater(
      client.planRoute(
        originStopId: 'A',
        destinationStopId: 'B',
        maxResults: 11,
      ),
      throwsArgumentError,
    );
    expect(requestCount, 0);
  });

  test('parses route results and reports backend errors', () async {
    final client = TransitPlanner(
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode([_stop('A', 'Origin')]), 200);
        }
        return http.Response(
          jsonEncode([
            {
              'transfers': 0,
              'rides': [
                {
                  'route_id': 'R1',
                  'route_name': 'LRT 1',
                  'route_long_name': 'North-South',
                  'mode': 'lrt1',
                  'boarding_stop': _stop('A', 'Origin'),
                  'alighting_stop': _stop('B', 'Destination'),
                  'stop_count': 11,
                },
              ],
            },
          ]),
          200,
        );
      }),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(client.close);

    final itinerary = (await client.planRoute(
      originStopId: 'A',
      destinationStopId: 'B',
    )).single;

    expect(itinerary.transfers, 0);
    expect(itinerary.rides.single.route.mode, TransitMode.lrt1);
    expect(itinerary.rides.single.alightingStop.name, 'Destination');

    final failingClient = TransitPlanner(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'detail': 'internal secret detail'}),
          404,
        ),
      ),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(failingClient.close);

    await expectLater(
      failingClient.loadStops(),
      throwsA(
        isA<TransitApiException>().having(
          (error) => error.message,
          'message',
          'A selected stop was not found. Refresh the stop list and try again.',
        ),
      ),
    );
  });

  test('maps network failures to a safe client message', () async {
    final client = TransitPlanner(
      client: MockClient(
        (_) async => throw http.ClientException('internal secret detail'),
      ),
      baseUri: Uri.parse('http://localhost:8000'),
    );
    addTearDown(client.close);

    await expectLater(
      client.loadStops(),
      throwsA(
        isA<TransitApiException>().having(
          (error) => error.message,
          'message',
          'Could not connect to the transit service. Check your connection and try again.',
        ),
      ),
    );
  });
}

Map<String, Object> _stop(
  String id,
  String name, {
  double latitude = 14.58,
  double longitude = 120.98,
}) => {'id': id, 'name': name, 'latitude': latitude, 'longitude': longitude};
