import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../core/map_config.dart';
import 'mock_places.dart';
import 'place_repository.dart';

class NominatimPlaceRepository implements PlaceRepository {
  NominatimPlaceRepository({
    http.Client? client,
    Uri? baseUri,
    this.minimumRequestInterval = const Duration(seconds: 1),
  }) : _client = client ?? http.Client(),
       _baseUri =
           baseUri ?? Uri.https('nominatim.openstreetmap.org', '/search');

  static const _userAgent = 'QuickRoute/1.0 (org.quickroute.eacmanila)';
  static const _searchViewbox = '120.85,14.80,121.15,14.35';
  static final _localRepository = MockPlaceRepository(places: mockPlaces);
  static DateTime? _lastRequestStarted;
  static DateTime? _rateLimitUntil;
  static Future<void> _requestQueue = Future<void>.value();

  final http.Client _client;
  final Uri _baseUri;
  final Duration minimumRequestInterval;
  final Map<String, List<Place>> _searchCache = {};
  final Map<String, Future<List<Place>>> _pendingSearches = {};

  @override
  Duration get debounceDuration => const Duration(milliseconds: 400);

  @override
  Future<List<Place>> search(
    String query, {
    PlaceFilter filter = PlaceFilter.all,
  }) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) return const [];
    final cacheKey = trimmedQuery.toLowerCase();
    final cached = _searchCache[cacheKey];
    if (cached != null) return _filterPlaces(cached, filter);
    final pending = _pendingSearches[cacheKey];
    if (pending != null) {
      return pending.then((places) => _filterPlaces(places, filter));
    }

    final search = _fetchPlaces(trimmedQuery);
    _pendingSearches[cacheKey] = search;
    try {
      final places = await search;
      if (_searchCache.length >= 100) {
        _searchCache.remove(_searchCache.keys.first);
      }
      _searchCache[cacheKey] = places;
      return _filterPlaces(places, filter);
    } finally {
      if (identical(_pendingSearches[cacheKey], search)) {
        _pendingSearches.remove(cacheKey);
      }
    }
  }

  Future<List<Place>> _fetchPlaces(String query) async {
    final uri = _baseUri.replace(
      queryParameters: {
        'q': query,
        'format': 'jsonv2',
        'addressdetails': '1',
        'countrycodes': 'ph',
        'viewbox': _searchViewbox,
        'bounded': '0',
        'limit': '30',
      },
    );
    final response = await _pacedGet(uri);
    if (response.statusCode == 429) {
      throw const PlaceSearchException(
        'OpenStreetMap search rate limit reached. Wait before retrying.',
      );
    }
    if (response.statusCode != 200) {
      throw PlaceSearchException(
        'OpenStreetMap search returned HTTP ${response.statusCode}.',
      );
    }

    late final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const PlaceSearchException(
        'OpenStreetMap search returned an invalid response.',
      );
    }
    if (decoded is! List) {
      throw const PlaceSearchException(
        'OpenStreetMap search returned an invalid response.',
      );
    }

    final bounds = MapConfig.bounds;
    final places = <Place>[];
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) {
        throw const PlaceSearchException(
          'OpenStreetMap search returned an invalid place.',
        );
      }
      final place = _placeFromJson(item);
      if (place.location.latitude < bounds.southWest.latitude ||
          place.location.latitude > bounds.northEast.latitude ||
          place.location.longitude < bounds.southWest.longitude ||
          place.location.longitude > bounds.northEast.longitude) {
        continue;
      }
      places.add(place);
    }
    final immutablePlaces = List<Place>.unmodifiable(places);
    return immutablePlaces;
  }

  Future<http.Response> _pacedGet(Uri uri) {
    final request = _requestQueue.then((_) async {
      final lastRequestStarted = _lastRequestStarted;
      if (lastRequestStarted != null) {
        var nextRequestTime = lastRequestStarted.add(minimumRequestInterval);
        final rateLimitUntil = _rateLimitUntil;
        if (rateLimitUntil != null && rateLimitUntil.isAfter(nextRequestTime)) {
          nextRequestTime = rateLimitUntil;
        }
        final wait = nextRequestTime.difference(DateTime.now());
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
      _lastRequestStarted = DateTime.now();
      final response = await _client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Accept-Language': 'en',
              'User-Agent': _userAgent,
            },
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 429) {
        _applyRetryAfter(response.headers['retry-after']);
      }
      return response;
    });
    _requestQueue = request.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return request.catchError((Object error) {
      if (error is TimeoutException) {
        throw const PlaceSearchException('OpenStreetMap search timed out.');
      }
      if (error is http.ClientException) {
        throw const PlaceSearchException(
          'OpenStreetMap search is unavailable. Check your connection and retry.',
        );
      }
      throw error;
    });
  }

  void _applyRetryAfter(String? value) {
    if (value == null) return;
    final seconds = int.tryParse(value);
    final retryAt = seconds == null
        ? DateTime.tryParse(value)?.toLocal()
        : DateTime.now().add(Duration(seconds: seconds));
    if (retryAt != null &&
        (_rateLimitUntil == null || retryAt.isAfter(_rateLimitUntil!))) {
      _rateLimitUntil = retryAt;
    }
  }

  Place _placeFromJson(Map<String, dynamic> json) {
    final latitude = _coordinate(json['lat'], -90, 90);
    final longitude = _coordinate(json['lon'], -180, 180);
    final address = json['address'];
    final Map<String, dynamic> addressMap = address is Map<String, dynamic>
        ? address
        : const <String, dynamic>{};
    final displayName = json['display_name'];
    final rawName = json['name'];
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : displayName is String && displayName.trim().isNotEmpty
        ? displayName.split(',').first.trim()
        : 'Unnamed place';
    final area = _addressArea(addressMap) ?? 'Manila';
    final type = _placeType(json['category'], json['type']);
    final osmType = json['osm_type'] is String
        ? json['osm_type'] as String
        : 'place';
    final osmId = json['osm_id']?.toString() ?? '$latitude-$longitude';

    return Place(
      id: 'osm-$osmType-$osmId',
      name: name,
      area: area,
      type: type,
      location: LatLng(latitude, longitude),
    );
  }

  double _coordinate(Object? value, double min, double max) {
    final coordinate = switch (value) {
      num number => number.toDouble(),
      String text => double.tryParse(text),
      _ => null,
    };
    if (coordinate == null ||
        !coordinate.isFinite ||
        coordinate < min ||
        coordinate > max) {
      throw const PlaceSearchException(
        'OpenStreetMap search returned invalid coordinates.',
      );
    }
    return coordinate;
  }

  String? _addressArea(Map<String, dynamic> address) {
    for (final key in const [
      'suburb',
      'city_district',
      'neighbourhood',
      'city',
      'town',
      'village',
    ]) {
      final value = address[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  PlaceType _placeType(Object? category, Object? type) {
    final value = '${category ?? ''} ${type ?? ''}'.toLowerCase();
    if (value.contains('station') || value.contains('railway')) {
      return PlaceType.station;
    }
    if (value.contains('bus_stop') ||
        value.contains('bus stop') ||
        value.contains('platform')) {
      return PlaceType.stop;
    }
    if (value.contains('school') ||
        value.contains('college') ||
        value.contains('university')) {
      return PlaceType.school;
    }
    if (value.contains('neighbourhood') || value.contains('suburb')) {
      return PlaceType.area;
    }
    return PlaceType.landmark;
  }

  bool _matchesFilter(Place place, PlaceFilter filter) => switch (filter) {
    PlaceFilter.all => true,
    PlaceFilter.stations => place.type == PlaceType.station,
    PlaceFilter.stops => place.type == PlaceType.stop,
    PlaceFilter.landmarks =>
      place.type == PlaceType.landmark ||
          place.type == PlaceType.school ||
          place.type == PlaceType.area,
  };

  List<Place> _filterPlaces(List<Place> places, PlaceFilter filter) =>
      List.unmodifiable(places.where((place) => _matchesFilter(place, filter)));

  @override
  List<Place> getRecentPlaces() => _localRepository.getRecentPlaces();

  @override
  List<Place> getSavedPlaces() => _localRepository.getSavedPlaces();
}

class PlaceSearchException implements Exception {
  const PlaceSearchException(this.message);

  final String message;

  @override
  String toString() => message;
}

final PlaceRepository defaultPlaceRepository = NominatimPlaceRepository();
