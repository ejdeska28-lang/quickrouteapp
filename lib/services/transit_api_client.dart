import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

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
  });

  final String id;
  final String shortName;
  final String longName;
  final TransitMode mode;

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
  });

  final TransitRoute route;
  final TransitStop boardingStop;
  final TransitStop alightingStop;
  final int stopCount;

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
    return TransitRide(
      route: TransitRoute(
        id: _stringField(json, 'route_id'),
        shortName: _stringField(json, 'route_name'),
        longName: _stringField(json, 'route_long_name'),
        mode: mode,
      ),
      boardingStop: TransitStop.fromJson(_objectField(json, 'boarding_stop')),
      alightingStop: TransitStop.fromJson(_objectField(json, 'alighting_stop')),
      stopCount: _intField(json, 'stop_count'),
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

class TransitApiException implements Exception {
  const TransitApiException(this.message, {this.requestUri});

  final String message;
  final Uri? requestUri;

  String get displayMessage =>
      requestUri == null ? message : '$message\nRequest URL: $requestUri';

  @override
  String toString() => displayMessage;
}

class TransitPlanner {
  TransitPlanner({http.Client? client, Uri? baseUri})
    : _client = client ?? http.Client(),
      _baseUri = baseUri ?? _defaultBaseUri();

  final http.Client _client;
  final Uri _baseUri;
  static const _requestTimeout = Duration(seconds: 15);

  static Uri _defaultBaseUri() {
    const configuredUrl = String.fromEnvironment(
      'QUICKROUTE_API_BASE_URL',
      defaultValue: '',
    );
    if (configuredUrl.isNotEmpty) return Uri.parse(configuredUrl);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return Uri.parse('http://10.0.2.2:8000');
    }
    return Uri.parse('http://127.0.0.1:8000');
  }

  Future<List<TransitStop>> loadStops({
    String query = '',
    int pageSize = 50,
  }) async {
    if (query.length > 100) {
      throw ArgumentError.value(
        query,
        'query',
        'Must be at most 100 characters.',
      );
    }
    if (pageSize < 1 || pageSize > 50) {
      throw ArgumentError.value(
        pageSize,
        'pageSize',
        'Must be between 1 and 50.',
      );
    }
    final stops = <TransitStop>[];
    final seenStopIds = <String>{};
    var offset = 0;
    while (true) {
      final uri = _baseUri
          .resolve('/api/v1/stops')
          .replace(
            queryParameters: {
              'q': query,
              'limit': '$pageSize',
              'offset': '$offset',
            },
          );
      final response = await _get(uri);
      final decoded = _decodeJson(response.body);
      if (decoded is! List) {
        throw const TransitApiException(
          'The transit API returned invalid stops.',
        );
      }
      final page = decoded
          .map((stop) => TransitStop.fromJson(_objectValue(stop, 'stop')))
          .toList();
      for (final stop in page) {
        if (!seenStopIds.add(stop.id)) {
          throw TransitApiException(
            'The transit API repeated a stop across pages.',
          );
        }
      }
      stops.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return List.unmodifiable(stops);
  }

  Future<List<TransitItinerary>> planRoute({
    required String originStopId,
    required String destinationStopId,
    int maxResults = 5,
  }) async {
    _validateStopId(originStopId, 'originStopId');
    _validateStopId(destinationStopId, 'destinationStopId');
    if (maxResults < 1 || maxResults > 10) {
      throw ArgumentError.value(
        maxResults,
        'maxResults',
        'Must be between 1 and 10.',
      );
    }
    final response = await _post(_baseUri.resolve('/api/v1/routes/plan'), {
      'origin_stop_id': originStopId,
      'destination_stop_id': destinationStopId,
      'max_results': maxResults,
    });
    final decoded = _decodeJson(response.body);
    if (decoded is! List) {
      throw const TransitApiException(
        'The transit API returned invalid routes.',
      );
    }
    return List.unmodifiable(
      decoded.map(
        (itinerary) =>
            TransitItinerary.fromJson(_objectValue(itinerary, 'itinerary')),
      ),
    );
  }

  Future<http.Response> _get(Uri uri) async {
    _ensureTransportIsAllowed();
    try {
      final response = await _client.get(uri).timeout(_requestTimeout);
      _ensureSuccess(response, uri);
      return response;
    } on TimeoutException {
      throw TransitApiException(
        'The transit API request timed out.',
        requestUri: uri,
      );
    } on http.ClientException {
      throw TransitApiException(
        'Could not connect to the transit service. Check your connection and try again.',
        requestUri: uri,
      );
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
          .timeout(_requestTimeout);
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
    final message = switch (response.statusCode) {
      404 =>
        'A selected stop was not found. Refresh the stop list and try again.',
      400 || 422 => 'The trip request is invalid. Check the selected stops.',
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

void _validateStopId(String value, String field) {
  if (value.trim().isEmpty || value.length > 100) {
    throw ArgumentError.value(
      value,
      field,
      'Must contain 1 to 100 characters.',
    );
  }
}
