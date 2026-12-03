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
}
