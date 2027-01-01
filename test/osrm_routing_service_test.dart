import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/services/osrm_routing_service.dart';

void main() {
  test(
    'requests the selected OSRM profile and decodes route geometry',
    () async {
      late Uri requestUri;
      final service = OsrmRoutingService(
        client: MockClient((request) async {
          requestUri = request.url;
          return http.Response(
            jsonEncode({
              'code': 'Ok',
              'routes': [
                {
                  'distance': 234.5,
                  'duration': 120,
                  'geometry': {
                    'type': 'LineString',
                    'coordinates': [
                      [120.9863, 14.5824],
                      [120.9870, 14.5830],
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
        walkingBaseUri: Uri.https('routing.test', '/route/v1/foot'),
        drivingBaseUri: Uri.https('routing.test', '/route/v1/driving'),
      );

      final route = await service.route(
        origin: const LatLng(14.5824, 120.9863),
        destination: const LatLng(14.5830, 120.9870),
        profile: OsrmProfile.walking,
      );

      expect(requestUri.path, contains('/route/v1/foot/120.986300,14.582400'));
      expect(requestUri.queryParameters['geometries'], 'geojson');
      expect(route.geometry, [
        const LatLng(14.5824, 120.9863),
        const LatLng(14.5830, 120.9870),
      ]);
      expect(route.distanceMeters, 234.5);
      expect(route.durationSeconds, 120);
    },
  );

  test('reports OSRM errors when no route is available', () async {
    final service = OsrmRoutingService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'code': 'NoRoute', 'message': 'No route found'}),
          200,
        ),
      ),
      walkingBaseUri: Uri.https('routing.test', '/route/v1/foot'),
      drivingBaseUri: Uri.https('routing.test', '/route/v1/driving'),
    );

    await expectLater(
      service.route(
        origin: const LatLng(14.5824, 120.9863),
        destination: const LatLng(14.5830, 120.9870),
        profile: OsrmProfile.driving,
      ),
      throwsA(isA<OsrmRoutingException>()),
    );
  });

  test('routes through ordered transit-stop waypoints', () async {
    late Uri requestUri;
    final service = OsrmRoutingService(
      client: MockClient((request) async {
        requestUri = request.url;
        return http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [
              {
                'distance': 1000,
                'duration': 300,
                'geometry': {
                  'type': 'LineString',
                  'coordinates': [
                    [120.98, 14.58],
                    [120.99, 14.59],
                    [121.0, 14.60],
                  ],
                },
              },
            ],
          }),
          200,
        );
      }),
      drivingBaseUri: Uri.https('routing.test', '/route/v1/driving'),
    );

    await service.routeThrough(
      origin: const LatLng(14.58, 120.98),
      waypoints: const [LatLng(14.59, 120.99)],
      destination: const LatLng(14.60, 121.0),
      profile: OsrmProfile.driving,
    );

    expect(
      requestUri.path,
      '/route/v1/driving/120.980000,14.580000;120.990000,14.590000;121.000000,14.600000',
    );
  });
}
