import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../data/transit_fare_rules.dart';

enum TransitMode { lrt1, lrt2, bus, jeepney }

class TransitStop {
  const TransitStop({
    required this.id,
    required this.name,
    required this.location,
  });

  final String id;
  final String name;
  final LatLng location;

  factory TransitStop.fromJson(Map<String, dynamic> json) => TransitStop(
    id: _stringField(json, 'id'),
    name: _stringField(json, 'name'),
    location: LatLng(
      _coordinateField(json, 'latitude', -90, 90),
      _coordinateField(json, 'longitude', -180, 180),
    ),
  );
}

class TransitRoute {
  const TransitRoute({
    required this.id,
    required this.shortName,
    required this.longName,
    required this.mode,
    this.fareClass,
  });

  final String id;
  final String shortName;
  final String longName;
  final TransitMode mode;
  final String? fareClass;

  String get modeLabel => switch (mode) {
    TransitMode.lrt1 => 'LRT-1',
    TransitMode.lrt2 => 'LRT-2',
    TransitMode.bus => 'Bus',
    TransitMode.jeepney => 'Jeepney',
  };
}

class TransitRide {
  const TransitRide({
    required this.route,
    required this.boardingStop,
    required this.alightingStop,
    required this.stopCount,
    this.estimatedMinutes,
    this.waitMinutes,
    this.fareQuote,
    this.geometry,
    this.geometryIsApproximate = true,
    this.stops = const [],
    this.serviceStatus,
  });

  final TransitRoute route;
  final TransitStop boardingStop;
  final TransitStop alightingStop;
  final int stopCount;
  final int? estimatedMinutes;
  final int? waitMinutes;
  final TransitApiFareQuote? fareQuote;
  final List<LatLng>? geometry;
  final bool geometryIsApproximate;
  final List<TransitStop> stops;
  final String? serviceStatus;

  factory TransitRide.fromJson(Map<String, dynamic> json) {
    final mode = switch (_stringField(json, 'mode')) {
      'lrt1' => TransitMode.lrt1,
      'lrt2' => TransitMode.lrt2,
      'bus' => TransitMode.bus,
      'jeepney' => TransitMode.jeepney,
      _ => throw const FormatException(
        'The transit API returned an unsupported transit mode.',
      ),
    };
    final boardingStop = TransitStop.fromJson(
      _objectField(json, 'boarding_stop'),
    );
    final alightingStop = TransitStop.fromJson(
      _objectField(json, 'alighting_stop'),
    );
    final stopsValue = json['stops'];
    final stops = stopsValue is List
        ? List<TransitStop>.unmodifiable(
            stopsValue.map(
              (stop) =>
                  TransitStop.fromJson(_objectValue(stop, 'transit stop')),
            ),
          )
        : const <TransitStop>[];
    return TransitRide(
      route: TransitRoute(
        id: _stringField(json, 'route_id'),
        shortName: _stringField(json, 'route_name'),
        longName: _stringField(json, 'route_long_name'),
        mode: mode,
        fareClass: _optionalStringField(json, 'fare_class'),
      ),
      boardingStop: boardingStop,
      alightingStop: alightingStop,
      stopCount: _intField(json, 'stop_count'),
      estimatedMinutes: _optionalIntField(json, 'estimated_minutes'),
      waitMinutes: _optionalIntField(json, 'wait_minutes'),
      fareQuote: json['fare_quote'] == null
          ? null
          : TransitApiFareQuote.fromJson(_objectField(json, 'fare_quote')),
      geometry: json['geometry'] == null
          ? null
          : _geometryField(json['geometry']),
      geometryIsApproximate:
          _optionalStringField(json, 'geometry_source') != 'gtfs_shape',
      stops: stops.length >= 2
          ? stops
          : List.unmodifiable([boardingStop, alightingStop]),
      serviceStatus: _optionalStringField(json, 'service_status'),
    );
  }
}

List<LatLng> _geometryField(Object? value) {
  if (value is! List || value.length < 2) {
    throw const FormatException('Transit API returned invalid ride geometry.');
  }
  return List.unmodifiable(
    value.map((point) {
      final object = _objectValue(point, 'geometry point');
      return LatLng(
        _coordinateField(object, 'latitude', -90, 90),
        _coordinateField(object, 'longitude', -180, 180),
      );
    }),
  );
}

class TransitApiFareQuote {
  const TransitApiFareQuote({
    required this.faresByPassenger,
    required this.source,
    required this.effectiveDate,
    required this.note,
    required this.verificationStatus,
    this.fareRange,
  });

  final Map<String, double> faresByPassenger;
  final String? source;
  final String? effectiveDate;
  final String? note;
  final String? verificationStatus;
  final FareRange? fareRange;

  factory TransitApiFareQuote.fromJson(Map<String, dynamic> json) {
    final faresValue = _objectField(json, 'fares_by_passenger');
    final fares = <String, double>{};
    for (final entry in faresValue.entries) {
      if (entry.value == null) continue;
      if (entry.value is! num || !(entry.value as num).isFinite) {
        throw const FormatException('Fare quote contains an invalid fare.');
      }
      fares[entry.key] = (entry.value as num).toDouble();
    }
    return TransitApiFareQuote(
      faresByPassenger: Map.unmodifiable(fares),
      source: _optionalStringField(json, 'source'),
      effectiveDate: _optionalStringField(json, 'effective_date'),
      note: _optionalStringField(json, 'note'),
      verificationStatus: _optionalStringField(json, 'verification_status'),
      fareRange: json['fare_range'] == null
          ? null
          : FareRange.fromJson(_objectField(json, 'fare_range')),
    );
  }
}

class TransitItinerary {
  const TransitItinerary({required this.rides, required this.transfers});

  final List<TransitRide> rides;
  final int transfers;

  factory TransitItinerary.fromJson(Map<String, dynamic> json) {
    final ridesValue = json['rides'];
    if (ridesValue is! List) {
      throw const FormatException('Route response has no rides list.');
    }
    return TransitItinerary(
      transfers: _intField(json, 'transfers'),
      rides: List.unmodifiable(
        ridesValue.map(
          (ride) => TransitRide.fromJson(_objectValue(ride, 'ride')),
        ),
      ),
    );
  }
}

class TransitTransferWalk {
  const TransitTransferWalk({
    required this.afterRideIndex,
    required this.fromStop,
    required this.toStop,
    required this.distanceMeters,
    required this.estimatedMinutes,
  });

  final int afterRideIndex;
  final TransitStop fromStop;
  final TransitStop toStop;
  final int distanceMeters;
  final int estimatedMinutes;

  factory TransitTransferWalk.fromJson(Map<String, dynamic> json) {
    final afterRideIndex = _intField(json, 'after_ride_index');
    final distanceMeters = _intField(json, 'distance_meters');
    final estimatedMinutes = _intField(json, 'estimated_minutes');
    if (afterRideIndex < 0 || distanceMeters < 0 || estimatedMinutes < 0) {
      throw const FormatException('Route response has an invalid transfer walk.');
    }
    return TransitTransferWalk(
      afterRideIndex: afterRideIndex,
      fromStop: TransitStop.fromJson(_objectField(json, 'from_stop')),
      toStop: TransitStop.fromJson(_objectField(json, 'to_stop')),
      distanceMeters: distanceMeters,
      estimatedMinutes: estimatedMinutes,
    );
  }
}

class TransitApiRoute {
  const TransitApiRoute({
    required this.id,
    required this.title,
    required this.transfers,
    required this.estimatedMinutes,
    required this.walkingDistanceMeters,
    this.accessWalkingDistanceMeters,
    this.egressWalkingDistanceMeters,
    required this.totalFare,
    required this.faresByPassenger,
    required this.rides,
    this.transferWalks = const [],
    this.transferWalkingDistanceMeters = 0,
    this.fareRange,
  });

  final String id;
  final String title;
  final int transfers;
  final int? estimatedMinutes;
  final int walkingDistanceMeters;
  final int? accessWalkingDistanceMeters;
  final int? egressWalkingDistanceMeters;
  final double? totalFare;
  final Map<String, double> faresByPassenger;
  final List<TransitRide> rides;
  final List<TransitTransferWalk> transferWalks;
  final int transferWalkingDistanceMeters;
  final FareRange? fareRange;

  factory TransitApiRoute.fromJson(Map<String, dynamic> json) {
    final ridesValue = json['legs'];
    if (ridesValue is! List) {
      throw const FormatException('Route response has no legs list.');
    }
    final rides = List<TransitRide>.unmodifiable(
      ridesValue.map(
        (ride) => TransitRide.fromJson(_objectValue(ride, 'ride')),
      ),
    );
    final transferWalksValue = json['transfer_walks'];
    final transferWalks = transferWalksValue is List
        ? List<TransitTransferWalk>.unmodifiable(
            transferWalksValue.map(
              (walk) => TransitTransferWalk.fromJson(
                _objectValue(walk, 'transfer walk'),
              ),
            ),
          )
        : const <TransitTransferWalk>[];
    if (transferWalks.any(
      (walk) => walk.afterRideIndex >= rides.length - 1,
    )) {
      throw const FormatException(
        'Route response has a transfer walk outside its ride sequence.',
      );
    }
    final transferWalkingValue = json['transfer_walking_distance_meters'];
    final transferWalkingDistanceMeters =
        transferWalkingValue ??
        transferWalks.fold<int>(
          0,
          (total, walk) => total + walk.distanceMeters,
        );
    if (transferWalkingDistanceMeters is! int ||
        transferWalkingDistanceMeters < 0 ||
        transferWalkingDistanceMeters !=
            transferWalks.fold<int>(
              0,
              (total, walk) => total + walk.distanceMeters,
            )) {
      throw const FormatException(
        'Route response has an invalid transfer walking distance.',
      );
    }
    final faresValue = json['fares_by_passenger'];
    if (faresValue is! Map) {
      throw const FormatException('Route response has no fare map.');
    }
    final fares = <String, double>{};
    for (final entry in faresValue.entries) {
      if (entry.key is! String) {
        throw const FormatException(
          'Route response has an invalid passenger fare key.',
        );
      }
      if (entry.value == null) continue;
      if (entry.value is! num || !(entry.value as num).isFinite) {
        throw const FormatException('Route response has an invalid fare.');
      }
      fares[entry.key] = (entry.value as num).toDouble();
    }
    final estimatedValue = json['estimated_minutes'];
    if (estimatedValue != null &&
        (estimatedValue is! int || estimatedValue < 0)) {
      throw const FormatException(
        'Route response has an invalid estimated_minutes value.',
      );
    }
    final walkingValue = json['walking_distance_meters'];
    if (walkingValue is! int || walkingValue < 0) {
      throw const FormatException(
        'Route response has an invalid walking_distance_meters value.',
      );
    }
    final accessWalkingValue = json['access_walking_distance_meters'];
    final egressWalkingValue = json['egress_walking_distance_meters'];
    if ((accessWalkingValue == null) != (egressWalkingValue == null) ||
        (accessWalkingValue != null &&
            (accessWalkingValue is! int ||
                accessWalkingValue < 0 ||
                egressWalkingValue is! int ||
                egressWalkingValue < 0 ||
                accessWalkingValue +
                        egressWalkingValue +
                        transferWalkingDistanceMeters !=
                    walkingValue))) {
      throw const FormatException(
        'Route response has invalid access or egress walking distances.',
      );
    }
    final totalValue = json['total_fare'];
    if (totalValue != null && (totalValue is! num || !totalValue.isFinite)) {
      throw const FormatException('Route response has an invalid fare.');
    }
    return TransitApiRoute(
      id: _stringField(json, 'id'),
      title: _stringField(json, 'title'),
      transfers: _intField(json, 'transfers'),
      estimatedMinutes: estimatedValue as int?,
      walkingDistanceMeters: walkingValue,
      accessWalkingDistanceMeters: accessWalkingValue as int?,
      egressWalkingDistanceMeters: egressWalkingValue as int?,
      totalFare: totalValue == null ? null : (totalValue as num).toDouble(),
      faresByPassenger: Map.unmodifiable(fares),
      fareRange: json['fare_range'] == null
          ? null
          : FareRange.fromJson(_objectField(json, 'fare_range')),
      rides: rides,
      transferWalks: transferWalks,
      transferWalkingDistanceMeters: transferWalkingDistanceMeters,
    );
  }
}

class TransitApiPlan {
  const TransitApiPlan({
    required this.routes,
    required this.originStop,
    required this.destinationStop,
    required this.dataSource,
    required this.feedVintage,
    required this.disclaimer,
  });

  final List<TransitApiRoute> routes;
  final TransitStop originStop;
  final TransitStop destinationStop;
  final String dataSource;
  final String feedVintage;
  final String disclaimer;

  factory TransitApiPlan.fromJson(Map<String, dynamic> json) {
    final routesValue = json['routes'];
    if (routesValue is! List) {
      throw const FormatException('Plan response has no routes list.');
    }
    return TransitApiPlan(
      routes: List.unmodifiable(
        routesValue.map(
          (route) => TransitApiRoute.fromJson(_objectValue(route, 'route')),
        ),
      ),
      originStop: TransitStop.fromJson(_objectField(json, 'origin_stop')),
      destinationStop: TransitStop.fromJson(
        _objectField(json, 'destination_stop'),
      ),
      dataSource: _stringField(json, 'data_source'),
      feedVintage: _stringField(json, 'feed_vintage'),
      disclaimer: _stringField(json, 'estimate_disclaimer'),
    );
  }
}

class TransitApiException implements Exception {
  const TransitApiException(this.message, {this.requestUri});

  final String message;
  final Uri? requestUri;

  String get displayMessage =>
      requestUri == null ? message : '$message\nRequest URL: $requestUri';

  @override
  String toString() => displayMessage;
}

class TransitApiUnsupportedAreaException extends TransitApiException {
  const TransitApiUnsupportedAreaException(super.message, {super.requestUri});
}

class TransitPlanner {
  TransitPlanner({
    http.Client? client,
    Uri? baseUri,
    this.requestTimeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client(),
       _baseUri = baseUri ?? _defaultBaseUri(),
       _baseUriOverride = baseUri;

  final http.Client _client;
  final Uri _baseUri;
  bool get isConfigured =>
      const String.fromEnvironment('QUICKROUTE_API_BASE_URL').isNotEmpty ||
      kReleaseMode ||
      _baseUriOverride != null;
  final Uri? _baseUriOverride;
  final Duration requestTimeout;
  static const _productionApiBaseUrl =
      'https://quickroute-transit-api.onrender.com';

  static Uri _defaultBaseUri() {
    const configuredUrl = String.fromEnvironment(
      'QUICKROUTE_API_BASE_URL',
      defaultValue: '',
    );
    if (configuredUrl.isNotEmpty) return Uri.parse(configuredUrl);
    if (kReleaseMode) return Uri.parse(_productionApiBaseUrl);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return Uri.parse('http://10.0.2.2:8000');
    }
    return Uri.parse('http://127.0.0.1:8000');
  }

  Future<TransitApiPlan> planRoute({
    required LatLng origin,
    required LatLng destination,
    DateTime? departureTime,
    int maxResults = 10,
  }) async {
    if (maxResults < 1 || maxResults > 10) {
      throw ArgumentError.value(
        maxResults,
        'maxResults',
        'Must be between 1 and 10.',
      );
    }
    if (!origin.latitude.isFinite ||
        !origin.longitude.isFinite ||
        origin.latitude < -90 ||
        origin.latitude > 90 ||
        origin.longitude < -180 ||
        origin.longitude > 180) {
      throw ArgumentError.value(origin, 'origin', 'Invalid coordinates.');
    }
    if (!destination.latitude.isFinite ||
        !destination.longitude.isFinite ||
        destination.latitude < -90 ||
        destination.latitude > 90 ||
        destination.longitude < -180 ||
        destination.longitude > 180) {
      throw ArgumentError.value(
        destination,
        'destination',
        'Invalid coordinates.',
      );
    }
    final response = await _post(_baseUri.resolve('/plan'), {
      'origin': {'latitude': origin.latitude, 'longitude': origin.longitude},
      'destination': {
        'latitude': destination.latitude,
        'longitude': destination.longitude,
      },
      'max_results': maxResults,
      'departure_time': (departureTime ?? DateTime.now()).toIso8601String(),
    });
    final decoded = _decodeJson(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const TransitApiException(
        'The transit API returned invalid plan data.',
      );
    }
    try {
      return TransitApiPlan.fromJson(decoded);
    } on FormatException catch (error) {
      throw TransitApiException(error.message);
    }
  }

  Future<http.Response> _post(Uri uri, Object body) async {
    _ensureTransportIsAllowed();
    try {
      final response = await _client
          .post(
            uri,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(requestTimeout);
      _ensureSuccess(response, uri);
      return response;
    } on TimeoutException {
      throw TransitApiException(
        'The transit API request timed out.',
        requestUri: uri,
      );
    } on http.ClientException {
      throw TransitApiException(
        'Could not connect to the transit service. Check that the backend is running and CORS allows this web app.',
        requestUri: uri,
      );
    }
  }

  void _ensureTransportIsAllowed() {
    if (_baseUri.host.isEmpty || _baseUri.userInfo.isNotEmpty) {
      throw const TransitApiException('The transit API URL is invalid.');
    }
    if (_baseUri.scheme != 'https' &&
        !(kDebugMode && _baseUri.scheme == 'http')) {
      throw const TransitApiException(
        'The transit API must use HTTPS outside debug builds.',
      );
    }
  }

  void _ensureSuccess(http.Response response, Uri uri) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    if (response.statusCode == 422) {
      try {
        final decoded = jsonDecode(response.body);
        final error = decoded is Map<String, dynamic> ? decoded['error'] : null;
        if (error is Map<String, dynamic> &&
            error['code'] == 'outside_supported_area') {
          final message = error['message'];
          throw TransitApiUnsupportedAreaException(
            message is String ? message : 'The selected location is outside the supported transit area.',
            requestUri: uri,
          );
        }
      } on FormatException {
        // Use the standard status-code message for malformed error bodies.
      }
    }
    final message = switch (response.statusCode) {
      404 => 'The transit API endpoint was not found.',
      400 || 422 => 'The trip request is invalid. Check the selected places.',
      >= 500 =>
        'The transit service encountered an error. Please try again later.',
      _ => 'The transit request failed. Please try again.',
    };
    throw TransitApiException(message, requestUri: uri);
  }

  dynamic _decodeJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const TransitApiException(
        'The transit service returned invalid data.',
      );
    }
  }

  void close() => _client.close();
}

Map<String, dynamic> _objectValue(Object? value, String field) {
  if (value is Map<String, dynamic>) return value;
  throw FormatException('Transit API returned an invalid $field object.');
}

Map<String, dynamic> _objectField(Map<String, dynamic> json, String field) =>
    _objectValue(json[field], field);

String _stringField(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is String) return value;
  throw FormatException('Transit API returned an invalid "$field" value.');
}

String? _optionalStringField(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException('Transit API returned an invalid "$field" value.');
}

double _numberField(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is num && value.isFinite) return value.toDouble();
  throw FormatException('Transit API returned an invalid "$field" value.');
}

double _coordinateField(
  Map<String, dynamic> json,
  String field,
  double minimum,
  double maximum,
) {
  final value = _numberField(json, field);
  if (value < minimum || value > maximum) {
    throw FormatException('Transit API returned an out-of-range coordinate.');
  }
  return value;
}

int _intField(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value is int) return value;
  throw FormatException('Transit API returned an invalid "$field" value.');
}

int? _optionalIntField(Map<String, dynamic> json, String field) {
  final value = json[field];
  if (value == null) return null;
  if (value is int && value >= 0) return value;
  throw FormatException('Transit API returned an invalid "$field" value.');
}
