import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quickroute/data/nominatim_place_repository.dart';
import 'package:quickroute/data/place_repository.dart';

void main() {
  test('coalesces overlapping identical searches into one request', () async {
    final responseCompleter = Completer<http.Response>();
    var requestCount = 0;
    final repository = NominatimPlaceRepository(
      client: MockClient((_) {
        requestCount++;
        return responseCompleter.future;
      }),
      baseUri: Uri.https('nominatim.test', '/search'),
      minimumRequestInterval: Duration.zero,
    );

    final allPlaces = repository.search('EAC');
    final stations = repository.search('eac', filter: PlaceFilter.stations);
    await Future<void>.delayed(Duration.zero);
    expect(requestCount, 1);

    responseCompleter.complete(
      http.Response(
        jsonEncode([
          {
            'osm_type': 'node',
            'osm_id': 123,
            'lat': '14.5824',
            'lon': '120.9863',
            'name': 'EAC Manila',
            'category': 'amenity',
            'type': 'university',
          },
        ]),
        200,
      ),
    );

    expect((await allPlaces).single.name, 'EAC Manila');
    expect(await stations, isEmpty);
    expect(repository.debounceDuration, const Duration(milliseconds: 400));
    expect(requestCount, 1);
  });

  test(
    'searches Nominatim with a Manila-biased query and identifying headers',
    () async {
      late Uri requestUri;
      late Map<String, String> requestHeaders;
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        requestUri = request.url;
        requestHeaders = request.headers;
        return http.Response(
          jsonEncode([
            {
              'osm_type': 'node',
              'osm_id': 123,
              'lat': '14.5824',
              'lon': '120.9863',
              'name': 'EAC Manila',
              'category': 'amenity',
              'type': 'university',
              'address': {'city': 'Manila'},
            },
          ]),
          200,
        );
      });
      final repository = NominatimPlaceRepository(
        client: client,
        baseUri: Uri.https('nominatim.test', '/search'),
        minimumRequestInterval: Duration.zero,
      );

      final places = await repository.search('EAC');
      final cachedPlaces = await repository.search('eac');

      expect(requestUri.queryParameters['format'], 'jsonv2');
      expect(requestUri.queryParameters['countrycodes'], 'ph');
      expect(
        requestUri.queryParameters['viewbox'],
        '120.85,14.80,121.15,14.35',
      );
      expect(requestUri.queryParameters['bounded'], '0');
      expect(requestUri.queryParameters['q'], 'EAC');
      expect(
        requestHeaders['User-Agent'],
        contains('org.quickroute.eacmanila'),
      );
      expect(places.single.name, 'EAC Manila');
      expect(places.single.type, PlaceType.school);
      expect(places.single.area, 'Manila');
      expect(cachedPlaces.single.id, places.single.id);
      expect(requestCount, 1);
    },
  );

  test(
    'filters returned places to the supported map area and requested type',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode([
            {
              'osm_type': 'node',
              'osm_id': 1,
              'lat': '14.5824',
              'lon': '120.9863',
              'name': 'Central Station',
              'category': 'railway',
              'type': 'station',
              'address': {'city': 'Manila'},
            },
            {
              'osm_type': 'node',
              'osm_id': 2,
              'lat': '14.7000',
              'lon': '121.0000',
              'name': 'Outside service area',
              'category': 'railway',
              'type': 'station',
              'address': {'city': 'Quezon City'},
            },
          ]),
          200,
        ),
      );
      final repository = NominatimPlaceRepository(
        client: client,
        baseUri: Uri.https('nominatim.test', '/search'),
        minimumRequestInterval: Duration.zero,
      );

      final places = await repository.search(
        'station',
        filter: PlaceFilter.stations,
      );

      expect(places, hasLength(1));
      expect(places.single.name, 'Central Station');
    },
  );

  test(
    'reports Nominatim service errors instead of treating them as empty',
    () async {
      final repository = NominatimPlaceRepository(
        client: MockClient((_) async => http.Response('busy', 429)),
        baseUri: Uri.https('nominatim.test', '/search'),
        minimumRequestInterval: Duration.zero,
      );

      await expectLater(
        repository.search('EAC'),
        throwsA(isA<PlaceSearchException>()),
      );
    },
  );
}
