import 'dart:convert';

class FareRange {
  const FareRange({
    required this.currency,
    required this.minimum,
    required this.maximum,
    required this.status,
    required this.fareBasis,
    required this.distanceSource,
    required this.distanceStatus,
    required this.availabilityReasons,
    required this.assumptions,
    required this.fractionalDistanceMethod,
    required this.note,
  });

  final String? currency;
  final double? minimum;
  final double? maximum;
  final String status;
  final Map<String, Object?> fareBasis;
  final String? distanceSource;
  final String? distanceStatus;
  final List<String> availabilityReasons;
  final List<String> assumptions;
  final String? fractionalDistanceMethod;
  final String? note;

  bool get hasAmountRange =>
      minimum != null &&
      maximum != null &&
      (status == 'available' || status == 'provisional');

  FareRange? forPassenger(String passenger) {
    final passengerKey = switch (passenger) {
      'Regular' => 'regular',
      'Student' => 'student',
      'Senior' || 'PWD / Senior' || 'PWD / Senior Citizen' => 'senior',
      'PWD' => 'pwd',
      _ => null,
    };
    if (passengerKey == null) return null;
    if (passengerKey == 'regular') {
      return hasAmountRange ? this : null;
    }

    final discountedRanges = fareBasis['discounted_ranges'];
    if (discountedRanges is! Map) return null;
    final selectedRange = discountedRanges[passengerKey];
    if (selectedRange is! Map) return null;
    final minimum = selectedRange['minimum'];
    final maximum = selectedRange['maximum'];
    if (minimum is! num ||
        maximum is! num ||
        !minimum.isFinite ||
        !maximum.isFinite ||
        minimum < 0 ||
        minimum > maximum) {
      return null;
    }
    return FareRange(
      currency: currency,
      minimum: minimum.toDouble(),
      maximum: maximum.toDouble(),
      status: status,
      fareBasis: Map.unmodifiable({
        ...fareBasis,
        'passenger': passengerKey,
        'discounts_included': true,
      }),
      distanceSource: distanceSource,
      distanceStatus: distanceStatus,
      availabilityReasons: availabilityReasons,
      assumptions: assumptions,
      fractionalDistanceMethod: fractionalDistanceMethod,
      note: note,
    );
  }

  factory FareRange.fromJson(Map<String, dynamic> json) {
    final minimum = _optionalFareAmount(json, 'minimum');
    final maximum = _optionalFareAmount(json, 'maximum');
    if (minimum != null && maximum != null && minimum > maximum) {
      throw const FormatException('Fare range minimum exceeds maximum.');
    }
    final fareBasisValue = json['fare_basis'];
    if (fareBasisValue != null && fareBasisValue is! Map) {
      throw const FormatException('Fare range has an invalid fare_basis.');
    }
    return FareRange(
      currency: _optionalString(json['currency']),
      minimum: minimum,
      maximum: maximum,
      status: _optionalString(json['status']) ?? 'unavailable',
      fareBasis: Map.unmodifiable(
        fareBasisValue == null
            ? <String, Object?>{}
            : Map<String, Object?>.from(fareBasisValue),
      ),
      distanceSource: _optionalString(json['distance_source']),
      distanceStatus: _optionalString(json['distance_status']),
      availabilityReasons: _stringList(json['availability_reasons']),
      assumptions: _stringList(json['assumptions']),
      fractionalDistanceMethod: _optionalString(
        json['fractional_distance_method'],
      ),
      note: _optionalString(json['note']),
    );
  }

  Map<String, Object?> toJson() => {
    'currency': currency,
    'minimum': minimum,
    'maximum': maximum,
    'status': status,
    'fare_basis': fareBasis,
    'distance_source': distanceSource,
    'distance_status': distanceStatus,
    'availability_reasons': availabilityReasons,
    'assumptions': assumptions,
    'fractional_distance_method': fractionalDistanceMethod,
    'note': note,
  };
}

double? _optionalFareAmount(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0) {
    throw const FormatException('Fare range contains an invalid amount.');
  }
  return value.toDouble();
}

String? _optionalString(Object? value) {
  if (value == null) return null;
  if (value is! String) {
    throw const FormatException('Fare range contains an invalid string field.');
  }
  return value;
}

List<String> _stringList(Object? value) {
  if (value == null) return const [];
  if (value is! List || value.any((item) => item is! String)) {
    throw const FormatException('Fare range contains an invalid string list.');
  }
  return List.unmodifiable(value.cast<String>());
}

class FareQuote {
  const FareQuote({
    required this.regular,
    required this.student,
    required this.senior,
    required this.pwd,
    required this.source,
    required this.effectiveDate,
    required this.note,
    this.verificationStatus,
    this.fareRange,
  });

  final double? regular;
  final double? student;
  final double? senior;
  final double? pwd;
  final String source;
  final String? effectiveDate;
  final String? note;
  final String? verificationStatus;
  final FareRange? fareRange;

  double? forPassenger(String passenger) => switch (passenger) {
    'Regular' => regular,
    'Student' => student,
    'Senior' || 'PWD / Senior' || 'PWD / Senior Citizen' => senior,
    'PWD' => pwd,
    _ => null,
  };
}

class TransitFareRules {
  TransitFareRules._(this._modes, this._fareCategories);

  factory TransitFareRules.fromJson(String contents) {
    final decoded = jsonDecode(contents);
    if (decoded is! Map<String, dynamic> ||
        decoded['modes'] is! Map<String, dynamic> ||
        decoded['fare_categories'] is! Map<String, dynamic>) {
      throw const FormatException('Fare configuration has no modes object.');
    }
    return TransitFareRules._(
      decoded['modes'] as Map<String, dynamic>,
      decoded['fare_categories'] as Map<String, dynamic>,
    );
  }

  final Map<String, dynamic> _modes;
  final Map<String, dynamic> _fareCategories;
  static const _routingFareClasses = {
    'ordinary_pub',
    'aircon_pub',
    'traditional_puj',
    'modern_electric_puj',
  };
  static const _jeepneyFareClasses = {'traditional_puj', 'modern_electric_puj'};
  static const _pubFareClasses = {'ordinary_pub', 'aircon_pub'};

  static bool isFareClassCompatible(String mode, String fareClass) =>
      switch (mode) {
        'Jeepney' => _jeepneyFareClasses.contains(fareClass),
        'City bus (PUB)' => _pubFareClasses.contains(fareClass),
        _ => false,
      };

  FareQuote? quote({
    required String mode,
    required double distanceKm,
    required String boardingStop,
    required String alightingStop,
    String? fareClass,
  }) {
    final key = switch (mode) {
      'LRT-1' => 'lrt1',
      'LRT-2' => 'lrt2',
      _ => null,
    };
    if (key != null) {
      final rule = _modes[key];
      if (rule is! Map<String, dynamic> || rule['verified'] != true) {
        return null;
      }
      final source = rule['source'];
      if (source is! String || source.isEmpty) return null;
      final note = _fareNote(rule);
      if (rule['type'] != 'station_matrix') return null;
      return _stationFare(
        rule,
        source: source,
        note: note,
        boardingStop: boardingStop,
        alightingStop: alightingStop,
      );
    }

    if (fareClass == null ||
        !_routingFareClasses.contains(fareClass) ||
        !isFareClassCompatible(mode, fareClass)) {
      return null;
    }
    final rule = _fareCategories[fareClass];
    if (rule is! Map<String, dynamic>) return null;
    final source = _string(rule['source_document']);
    if (source == null) return null;
    return _distanceFare(
      rule,
      source: source,
      note: _fareNote(rule),
      distanceKm: distanceKm,
    );
  }

  FareQuote? _distanceFare(
    Map<String, dynamic> rule, {
    required String source,
    required String? note,
    required double distanceKm,
  }) {
    if (!distanceKm.isFinite || distanceKm <= 0 || distanceKm % 1 != 0) {
      return null;
    }
    final wholeKm = distanceKm.toInt();
    final maximumDistance = _number(rule['maximum_table_distance_km']);
    if (maximumDistance != null && wholeKm > maximumDistance) return null;

    final regularRate = _moneyCents(rule['succeeding_km_rate']);
    final discountedRate = _moneyCents(rule['discounted_succeeding_km_rate']);
    final baseFare = _moneyCents(rule['base_fare']);
    final baseKm = _number(rule['base_distance_km']);
    final discountedBaseFare = _moneyCents(rule['discounted_base_fare']);
    final increment = _moneyCents(rule['rounding_increment']);
    if (rule['calculation'] != 'base_plus_succeeding_km' ||
        regularRate == null ||
        discountedRate == null ||
        baseFare == null ||
        baseKm == null ||
        baseKm < 0 ||
        baseKm % 1 != 0 ||
        discountedBaseFare == null ||
        increment == null ||
        increment <= 0) {
      return null;
    }
    final extraKm = wholeKm > baseKm.toInt() ? wholeKm - baseKm.toInt() : 0;
    final regularCents = _roundCents(
      baseFare + extraKm * regularRate,
      increment,
    );
    final discountedCents = _roundCents(
      discountedBaseFare + extraKm * discountedRate,
      increment,
    );
    return FareQuote(
      regular: regularCents / 100,
      student: discountedCents / 100,
      senior: discountedCents / 100,
      pwd: discountedCents / 100,
      source: source,
      effectiveDate: _string(rule['effective_date']),
      note: note,
      verificationStatus: _string(rule['verification_status']),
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

  int? _moneyCents(Object? value) {
    final amount = _number(value);
    if (amount == null) return null;
    return (amount * 100).round();
  }

  int _roundCents(int value, int increment) =>
      ((value + increment ~/ 2) ~/ increment) * increment;

  double? _number(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;

  String? _string(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  String _normalize(String value) =>
      value.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
}
