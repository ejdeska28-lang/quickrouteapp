import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

enum OsrmProfile { walking, driving }

class OsrmRouteResult {
  const OsrmRouteResult({
    required this.geometry,
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final List<LatLng> geometry;
  final double distanceMeters;
  final double durationSeconds;
}

abstract interface class RouteGeometryService {
  Future<OsrmRouteResult> route({
    required LatLng origin,
    required LatLng destination,
    required OsrmProfile profile,
  });

  Future<OsrmRouteResult> routeThrough({
    required LatLng origin,
    required List<LatLng> waypoints,
    required LatLng destination,
    required OsrmProfile profile,
  });
}

class OsrmRoutingService implements RouteGeometryService {
  OsrmRoutingService({
    http.Client? client,
    Uri? walkingBaseUri,
    Uri? drivingBaseUri,
    Duration requestTimeout = const Duration(seconds: 12),
  }) : _client = client ?? http.Client(),
       _walkingBaseUri =
           walkingBaseUri ??
           _configuredUri(
             'OSRM_WALKING_URL',
             _walkingUrlDefine,
             'https://routing.openstreetmap.de/routed-foot/route/v1/foot',
           ),
       _drivingBaseUri =
           drivingBaseUri ??
           _configuredUri(
             'OSRM_DRIVING_URL',
             _drivingUrlDefine,
             'https://router.project-osrm.org/route/v1/driving',
           ),
       _timeout = requestTimeout;

  static const _userAgent = 'QuickRoute/1.0 (org.quickroute.eacmanila)';
  static const _walkingUrlDefine = String.fromEnvironment('OSRM_WALKING_URL');
  static const _drivingUrlDefine = String.fromEnvironment('OSRM_DRIVING_URL');

  final http.Client _client;
  final Uri _walkingBaseUri;
  final Uri _drivingBaseUri;
  final Duration _timeout;
  final Map<String, OsrmRouteResult> _cache = {};

  static Uri _configuredUri(String key, String dartDefine, String fallback) {
    final value = dartDefine.isNotEmpty ? dartDefine : fallback;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw FormatException('$key must be an HTTP(S) OSRM route URL.');
    }
    return uri;
  }

  @override
  Future<OsrmRouteResult> route({
    required LatLng origin,
    required LatLng destination,
    required OsrmProfile profile,
  }) => routeThrough(
    origin: origin,
    waypoints: const [],
    destination: destination,
    profile: profile,
  );

  @override
  Future<OsrmRouteResult> routeThrough({
    required LatLng origin,
    required List<LatLng> waypoints,
    required LatLng destination,
    required OsrmProfile profile,
  }) async {
    _validateCoordinate(origin);
    for (final waypoint in waypoints) {
      _validateCoordinate(waypoint);
    }
    _validateCoordinate(destination);
    final routePoints = <LatLng>[];
    for (final point in [origin, ...waypoints, destination]) {
      if (routePoints.isEmpty || routePoints.last != point) {
        routePoints.add(point);
      }
    }
    if (routePoints.length < 2) {
      throw const OsrmRoutingException(
        'OSRM requires two distinct route coordinates.',
      );
    }

    final key = [
      profile.name,
      for (final point in routePoints)
        '${point.latitude.toStringAsFixed(6)},'
            '${point.longitude.toStringAsFixed(6)}',
    ].join('|');
    final cached = _cache[key];
    if (cached != null) return cached;

    final baseUri = profile == OsrmProfile.walking
        ? _walkingBaseUri
        : _drivingBaseUri;
    final coordinates = routePoints
        .map(
          (point) =>
              '${_formatCoordinate(point.longitude)},'
              '${_formatCoordinate(point.latitude)}',
        )
        .join(';');
    final uri =
        Uri.parse(
          '${baseUri.toString().replaceFirst(RegExp(r'/+$'), '')}/$coordinates',
        ).replace(
          queryParameters: const {
            'overview': 'full',
            'geometries': 'geojson',
            'steps': 'false',
          },
        );

    late final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'User-Agent': _userAgent})
          .timeout(_timeout);
    } on TimeoutException {
      throw const OsrmRoutingException('OSRM route request timed out.');
    } on http.ClientException {
      throw const OsrmRoutingException(
        'OSRM routing is unavailable. Check your connection and retry.',
      );
    }
    if (response.statusCode != 200) {
      throw OsrmRoutingException('OSRM returned HTTP ${response.statusCode}.');
    }

    late final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const OsrmRoutingException('OSRM returned an invalid response.');
    }
    if (decoded is! Map<String, dynamic> || decoded['code'] != 'Ok') {
      final message = decoded is Map<String, dynamic>
          ? decoded['message']
          : null;
      throw OsrmRoutingException(
        message is String && message.isNotEmpty
            ? 'OSRM could not find a route: $message'
            : 'OSRM could not find a route.',
      );
    }
    final routes = decoded['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) {
      throw const OsrmRoutingException('OSRM returned no route geometry.');
    }
    final route = routes.first as Map<String, dynamic>;
    final result = _parseRoute(route);
    _cache[key] = result;
    return result;
  }

  OsrmRouteResult _parseRoute(Map<String, dynamic> route) {
    final geometry = route['geometry'];
    final coordinates = geometry is Map<String, dynamic>
        ? geometry['coordinates']
        : null;
    if (coordinates is! List || coordinates.length < 2) {
      throw const OsrmRoutingException('OSRM returned invalid route geometry.');
    }

    final points = <LatLng>[];
    for (final coordinate in coordinates) {
      if (coordinate is! List || coordinate.length < 2) {
        throw const OsrmRoutingException(
          'OSRM returned invalid route coordinates.',
        );
      }
      final longitude = _number(coordinate[0]);
      final latitude = _number(coordinate[1]);
      final point = LatLng(latitude, longitude);
      _validateCoordinate(point);
      points.add(point);
    }

    final distanceMeters = _number(route['distance']);
    final durationSeconds = _number(route['duration']);
    if (distanceMeters < 0 || durationSeconds < 0) {
      throw const OsrmRoutingException(
        'OSRM returned invalid route measurements.',
      );
    }
    return OsrmRouteResult(
      geometry: List.unmodifiable(points),
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
    );
  }

  double _number(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    throw const OsrmRoutingException(
      'OSRM returned invalid route measurements.',
    );
  }

  String _formatCoordinate(double value) => value.toStringAsFixed(6);

  void _validateCoordinate(LatLng point) {
    if (!point.latitude.isFinite ||
        point.latitude < -90 ||
        point.latitude > 90 ||
        !point.longitude.isFinite ||
        point.longitude < -180 ||
        point.longitude > 180) {
      throw const OsrmRoutingException('Route coordinates are invalid.');
    }
  }
}

class OsrmRoutingException implements Exception {
  const OsrmRoutingException(this.message);

  final String message;

  @override
  String toString() => message;
}
