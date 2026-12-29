import 'dart:convert';

import 'package:flutter/services.dart';

class Lrt1ServiceHoursReference {
  const Lrt1ServiceHoursReference({
    required this.effectiveDate,
    required this.firstTrainFromDrSantosWeekday,
    required this.firstTrainFromDrSantosWeekend,
    required this.firstTrainFromFpjWeekday,
    required this.firstTrainFromFpjWeekend,
    required this.lastTrainFromDrSantosWeekday,
    required this.lastTrainFromDrSantosWeekend,
    required this.lastTrainFromFpjWeekday,
    required this.lastTrainFromFpjWeekend,
    required this.station,
    required this.stationDirection,
    required this.stationOpeningWeekday,
    required this.stationOpeningWeekend,
    required this.stationClosingWeekday,
    required this.stationClosingWeekend,
    required this.terminalSource,
    required this.stationSource,
  });

  final String effectiveDate;
  final String firstTrainFromDrSantosWeekday;
  final String firstTrainFromDrSantosWeekend;
  final String firstTrainFromFpjWeekday;
  final String firstTrainFromFpjWeekend;
  final String lastTrainFromDrSantosWeekday;
  final String lastTrainFromDrSantosWeekend;
  final String lastTrainFromFpjWeekday;
  final String lastTrainFromFpjWeekend;
  final String station;
  final String stationDirection;
  final String stationOpeningWeekday;
  final String stationOpeningWeekend;
  final String stationClosingWeekday;
  final String stationClosingWeekend;
  final String terminalSource;
  final String stationSource;

  static Future<Lrt1ServiceHoursReference> loadFromAssets({
    AssetBundle? bundle,
  }) async {
    final contents = await (bundle ?? rootBundle).loadString(
      'docs/data/reference/service_schedules.json',
    );
    final decoded = jsonDecode(contents);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Service schedules must be a JSON object.');
    }

    final lines = _requiredMap(decoded, 'lines');
    final lrt1 = _requiredMap(lines, 'lrt1');
    final source = _requiredMap(lrt1, 'source');
    final directions = _requiredMap(lrt1, 'directions');
    final northbound = _requiredMap(directions, 'northbound');
    final southbound = _requiredMap(directions, 'southbound');
    final northFirst = _requiredMap(northbound, 'first_train');
    final southFirst = _requiredMap(southbound, 'first_train');
    final northLast = _requiredMap(northbound, 'last_train');
    final southLast = _requiredMap(southbound, 'last_train');
    final station = _requiredMap(lrt1, 'observed_station_signage');
    final opening = _requiredMap(station, 'opening');
    final closing = _requiredMap(station, 'closing');

    return Lrt1ServiceHoursReference(
      effectiveDate: _requiredString(source, 'effective_date'),
      firstTrainFromDrSantosWeekday: _requiredString(northFirst, 'weekday'),
      firstTrainFromDrSantosWeekend: _requiredString(
        northFirst,
        'weekend_and_holidays',
      ),
      firstTrainFromFpjWeekday: _requiredString(southFirst, 'weekday'),
      firstTrainFromFpjWeekend: _requiredString(
        southFirst,
        'weekend_and_holidays',
      ),
      lastTrainFromDrSantosWeekday: _requiredString(northLast, 'weekday'),
      lastTrainFromDrSantosWeekend: _requiredString(
        northLast,
        'weekend_and_holidays',
      ),
      lastTrainFromFpjWeekday: _requiredString(southLast, 'weekday'),
      lastTrainFromFpjWeekend: _requiredString(
        southLast,
        'weekend_and_holidays',
      ),
      station: _requiredString(station, 'station'),
      stationDirection: _requiredString(station, 'direction'),
      stationOpeningWeekday: _requiredString(opening, 'weekday'),
      stationOpeningWeekend: _requiredString(opening, 'weekend_and_holidays'),
      stationClosingWeekday: _requiredString(closing, 'weekday'),
      stationClosingWeekend: _requiredString(closing, 'weekend_and_holidays'),
      terminalSource: _requiredString(source, 'url'),
      stationSource: _requiredString(station, 'source'),
    );
  }

  String get displayText => [
    'First train from Dr. Santos: '
        '${_formatTime(firstTrainFromDrSantosWeekday)} weekdays; '
        '${_formatTime(firstTrainFromDrSantosWeekend)} weekends and holidays.',
    'First train from Fernando Poe Jr.: '
        '${_formatTime(firstTrainFromFpjWeekday)} weekdays; '
        '${_formatTime(firstTrainFromFpjWeekend)} weekends and holidays.',
    'Last train from Dr. Santos: '
        '${_formatTime(lastTrainFromDrSantosWeekday)} weekdays; '
        '${_formatTime(lastTrainFromDrSantosWeekend)} weekends and holidays.',
    'Last train from Fernando Poe Jr.: '
        '${_formatTime(lastTrainFromFpjWeekday)} weekdays; '
        '${_formatTime(lastTrainFromFpjWeekend)} weekends and holidays.',
    '$station station ($stationDirection): opens '
        '${_formatTime(stationOpeningWeekday)} weekdays / '
        '${_formatTime(stationOpeningWeekend)} weekends and holidays; closes '
        '${_formatTime(stationClosingWeekday)} weekdays / '
        '${_formatTime(stationClosingWeekend)} weekends and holidays.',
    'Terminal schedule effective $effectiveDate. Terminal hours: '
        '$terminalSource',
    'Station-signage source: $stationSource',
    'Reference only: these hours do not confirm a specific departure, '
        'headway, holiday exception, or live service status. Verify with LRMC '
        'before travel.',
  ].join('\n\n');

  static Map<String, dynamic> _requiredMap(
    Map<String, dynamic> value,
    String key,
  ) {
    final result = value[key];
    if (result is! Map<String, dynamic>) {
      throw FormatException('Service schedule field "$key" must be an object.');
    }
    return result;
  }

  static String _requiredString(Map<String, dynamic> value, String key) {
    final result = value[key];
    if (result is! String || result.trim().isEmpty) {
      throw FormatException('Service schedule field "$key" must be a string.');
    }
    return result;
  }

  static String _formatTime(String value) {
    final parts = value.split(':');
    if (parts.length != 2) {
      throw FormatException('Invalid 24-hour time "$value".');
    }
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || hour > 23 || minute == null || minute > 59) {
      throw FormatException('Invalid 24-hour time "$value".');
    }
    final suffix = hour < 12 ? 'AM' : 'PM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour:${parts[1]} $suffix';
  }
}
