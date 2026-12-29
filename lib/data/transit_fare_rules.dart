import 'dart:convert';
import 'dart:math' as math;

class FareQuote {
  const FareQuote({
    required this.regular,
    required this.student,
    required this.senior,
    required this.pwd,
    required this.source,
    required this.effectiveDate,
    required this.note,
  });

  final double? regular;
  final double? student;
  final double? senior;
  final double? pwd;
  final String source;
  final String? effectiveDate;
  final String? note;

  double? forPassenger(String passenger) => switch (passenger) {
    'Regular' => regular,
    'Student' => student,
    'Senior' || 'PWD / Senior' || 'PWD / Senior Citizen' => senior,
    'PWD' => pwd,
    _ => null,
  };
}

class TransitFareRules {
  TransitFareRules._(this._modes);

  factory TransitFareRules.fromJson(String contents) {
    final decoded = jsonDecode(contents);
    if (decoded is! Map<String, dynamic> ||
        decoded['modes'] is! Map<String, dynamic>) {
      throw const FormatException('Fare configuration has no modes object.');
    }
    return TransitFareRules._(decoded['modes'] as Map<String, dynamic>);
  }

  final Map<String, dynamic> _modes;

  FareQuote? quote({
    required String mode,
    required double distanceKm,
    required String boardingStop,
    required String alightingStop,
  }) {
    final key = switch (mode) {
      'LRT-1' => 'lrt1',
      'LRT-2' => 'lrt2',
      'Jeepney' => 'jeepney',
      'City bus (PUB)' => 'bus',
      _ => null,
    };
    if (key == null) return null;
    final rule = _modes[key];
    if (rule is! Map<String, dynamic> || rule['verified'] != true) return null;

    final source = rule['source'];
    if (source is! String || source.isEmpty) return null;
    final note = _fareNote(rule);
    if (rule['type'] == 'station_matrix') {
      return _stationFare(
        rule,
        source: source,
        note: note,
        boardingStop: boardingStop,
        alightingStop: alightingStop,
      );
    }
    return _distanceFare(
      rule,
      source: source,
      note: note,
      distanceKm: distanceKm,
    );
  }

  FareQuote? _distanceFare(
    Map<String, dynamic> rule, {
    required String source,
    required String? note,
    required double distanceKm,
  }) {
    final baseFare = _number(rule['base_fare']);
    final baseKm = _number(rule['base_km']);
    final perKm = _number(rule['per_km']);
    final discountedBaseFare = _number(rule['discounted_base_fare']);
    final discountedPerKm = _number(rule['discounted_per_km']);
    final roundTo = _number(rule['round_to']);
    if (baseFare == null ||
        baseKm == null ||
        perKm == null ||
        discountedBaseFare == null ||
        discountedPerKm == null ||
        roundTo == null ||
        distanceKm.isNaN ||
        distanceKm.isInfinite ||
        distanceKm < 0 ||
        roundTo <= 0) {
      return null;
    }
    final extraKm = math.max(0, distanceKm - baseKm);
    final regular = _roundTo(baseFare + extraKm * perKm, roundTo);
    final discounted = _roundTo(
      discountedBaseFare + extraKm * discountedPerKm,
      roundTo,
    );
    return FareQuote(
      regular: regular,
      student: discounted,
      senior: discounted,
      pwd: discounted,
      source: source,
      effectiveDate: _string(rule['effective']),
      note: note,
    );
  }

  FareQuote? _stationFare(
    Map<String, dynamic> rule, {
    required String source,
    required String? note,
    required String boardingStop,
    required String alightingStop,
  }) {
    final stationsValue = rule['stations'];
    final feedStopNamesValue = rule['feed_stop_names'];
    final ticketTypesValue = rule['ticket_types'];
    final defaultTicket = rule['default_ticket'];
    if (stationsValue is! List ||
        stationsValue.any((value) => value is! String) ||
        feedStopNamesValue is! Map<String, dynamic> ||
        ticketTypesValue is! Map<String, dynamic> ||
        defaultTicket is! String) {
      return null;
    }
    final stations = stationsValue.cast<String>();
    final boarding = _stationName(boardingStop, feedStopNamesValue);
    final alighting = _stationName(alightingStop, feedStopNamesValue);
    final fromIndex = stations.indexWhere(
      (station) => _normalize(station) == _normalize(boarding),
    );
    final toIndex = stations.indexWhere(
      (station) => _normalize(station) == _normalize(alighting),
    );
    if (fromIndex < 0 || toIndex < 0) return null;

    final ticket = ticketTypesValue[defaultTicket];
    if (ticket is! Map<String, dynamic>) return null;
    final regularMatrix = _matrixFare(ticket['regular'], fromIndex, toIndex);
    final discountedMatrix = _matrixFare(
      ticket['discounted'],
      fromIndex,
      toIndex,
    );
    if (regularMatrix == null || discountedMatrix == null) return null;

    final temporaryDiscountValue = rule['temporary_discount'];
    final temporaryDiscount = temporaryDiscountValue is Map<String, dynamic>
        ? temporaryDiscountValue
        : null;
    final allPassengersDiscounted =
        temporaryDiscount != null &&
        temporaryDiscount['active'] == true &&
        temporaryDiscount['regular_uses'] == 'discounted';
    final regular = allPassengersDiscounted ? discountedMatrix : regularMatrix;
    final temporaryEffectiveDate = allPassengersDiscounted
        ? _string(temporaryDiscount['effective'])
        : null;
    final effectiveDate =
        temporaryEffectiveDate ??
        _string(rule['regular_effective']) ??
        _string(rule['effective']);
    final temporarySource = allPassengersDiscounted
        ? _string(temporaryDiscount['source'])
        : null;
    final temporaryNote = allPassengersDiscounted
        ? _string(temporaryDiscount['note'])
        : null;
    final eligibleFare = allPassengersDiscounted ? regular : discountedMatrix;
    return FareQuote(
      regular: regular,
      student: eligibleFare,
      senior: eligibleFare,
      pwd: eligibleFare,
      source: temporarySource == null ? source : '$source $temporarySource',
      effectiveDate: effectiveDate,
      note: _combineNotes(note, temporaryNote),
    );
  }

  String _stationName(String stopName, Map<String, dynamic> feedStopNames) {
    final direct = feedStopNames[stopName];
    if (direct is String) return direct;
    return stopName.replaceFirst(RegExp(r'\s+LRT$', caseSensitive: false), '');
  }

  String? _fareNote(Map<String, dynamic> rule) {
    final note = _string(rule['note']);
    final discountNote = _string(rule['discount_note']);
    final signageNote = _string(rule['signage_note']);
    return [note, discountNote, signageNote].whereType<String>().join(' ');
  }

  String? _combineNotes(String? first, String? second) {
    if (first == null) return second;
    if (second == null) return first;
    return '$first $second';
  }

  double? _matrixFare(Object? value, int row, int column) {
    if (value is! List || row >= value.length) return null;
    final fareRow = value[row];
    if (fareRow is! List || column >= fareRow.length) return null;
    return _number(fareRow[column]);
  }

  double _roundTo(double value, double increment) =>
      (value / increment).round() * increment;

  double? _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;

  String? _string(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
}
