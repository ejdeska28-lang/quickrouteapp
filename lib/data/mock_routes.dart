import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'place_repository.dart';
import 'transit_fare_rules.dart';

enum RouteStepKind { walking, waiting, boarding, riding, transfer, alighting }

class RouteStep {
  const RouteStep({
    required this.kind,
    required this.segmentIndex,
    required this.title,
    required this.instructions,
    required this.durationMinutes,
    this.distanceMeters = 0,
  });

  final RouteStepKind kind;
  final int segmentIndex;
  final String title;
  final String instructions;
  final int durationMinutes;
  final int distanceMeters;
}

class Segment {
  const Segment({
    required this.transportMode,
    required this.origin,
    required this.destination,
    required this.direction,
    required this.estimatedMinutes,
    required this.fare,
    this.originPlace,
    this.destinationPlace,
    this.stops,
    this.walkingDistance,
    List<LatLng>? geometry,
    List<LatLng>? path,
    this.intermediateStops = const [],
    this.fareQuote,
    this.geometryIsApproximate = false,
    this.geometryIsRoutedApproximation = false,
    this.waitMinutes,
    String? routeName,
    this.routeCode,
    this.serviceStatus,
    String? startName,
    String? endName,
    this._distanceMeters,
    this._instructions,
    this.durationAvailable = true,
    this.fareAvailable = true,
  }) : geometry = geometry ?? path,
       routeName = routeName ?? direction,
       startName = startName ?? origin,
       endName = endName ?? destination;

  final String transportMode;
  final String origin;
  final String destination;
  final String direction;
  final int estimatedMinutes;
  final double fare;
  final Place? originPlace;
  final Place? destinationPlace;
  final int? stops;
  final int? walkingDistance;
  final List<LatLng>? geometry;
  final List<Place> intermediateStops;
  final FareQuote? fareQuote;
  final bool geometryIsApproximate;
  final bool geometryIsRoutedApproximation;
  final int? waitMinutes;
  final String routeName;
  final String? routeCode;
  final String? serviceStatus;
  final String startName;
  final String endName;
  final int? _distanceMeters;
  final String? _instructions;
  final bool durationAvailable;
  final bool fareAvailable;

  int get durationMinutes => estimatedMinutes;
  int get stopCount => stops ?? 0;
  String get instructions => _instructions ?? direction;
  List<LatLng> get path => geometry ?? const [];

  int get distanceMeters {
    if (_distanceMeters case final distance?) return distance;
    if (path.length < 2) return walkingDistance ?? 0;
    var distance = 0.0;
    for (var index = 1; index < path.length; index++) {
      distance += const Distance().as(
        LengthUnit.Meter,
        path[index - 1],
        path[index],
      );
    }
    return distance.round();
  }

  double? fareForPassenger(String passenger) {
    final quote = fareQuote;
    if (quote != null) return quote.forPassenger(passenger);
    if (!fareAvailable) return null;
    return passenger == 'Regular' ? fare : null;
  }

  Segment copyWith({
    List<LatLng>? geometry,
    int? estimatedMinutes,
    int? walkingDistance,
    int? distanceMeters,
    FareQuote? fareQuote,
    bool? geometryIsApproximate,
    bool? geometryIsRoutedApproximation,
    bool? durationAvailable,
    int? waitMinutes,
  }) => Segment(
    transportMode: transportMode,
    origin: origin,
    destination: destination,
    direction: direction,
    estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
    fare: fare,
    originPlace: originPlace,
    destinationPlace: destinationPlace,
    stops: stops,
    walkingDistance: walkingDistance ?? this.walkingDistance,
    geometry: geometry ?? this.geometry,
    intermediateStops: intermediateStops,
    routeName: routeName,
    routeCode: routeCode,
    serviceStatus: serviceStatus,
    startName: startName,
    endName: endName,
    distanceMeters: distanceMeters ?? _distanceMeters,
    instructions: _instructions,
    fareQuote: fareQuote ?? this.fareQuote,
    geometryIsApproximate: geometryIsApproximate ?? this.geometryIsApproximate,
    geometryIsRoutedApproximation:
        geometryIsRoutedApproximation ?? this.geometryIsRoutedApproximation,
    waitMinutes: waitMinutes ?? this.waitMinutes,
    durationAvailable: durationAvailable ?? this.durationAvailable,
    fareAvailable: fareAvailable,
  );
}

typedef TransportLeg = Segment;

int totalRouteDurationMinutes(Iterable<Segment> segments) => segments.fold(
  0,
  (total, segment) =>
      total +
      segment.durationMinutes +
      (segment.transportMode == 'Walk' ? 0 : segment.waitMinutes ?? 0),
);

class RouteOption {
  const RouteOption({
    required this.id,
    required this.label,
    required this.title,
    required this.legs,
    required this.estimatedMinutes,
    required this.totalFare,
    required this.transfers,
    required this.walkingDistance,
    required this.isRecommended,
    this.tags = const {},
    this.originPlace,
    this.destinationPlace,
    this.geometry,
    this.faresByPassengerType,
    this.fareRange,
    this.departureTime,
    this.waitingMinutes = 0,
    this.headwayEstimateAvailable = false,
    this.dataSource,
    this.durationAvailable = true,
  });

  final String id;
  final String label;
  final String title;
  final List<Segment> legs;
  final int estimatedMinutes;
  final double totalFare;
  final int transfers;
  final int walkingDistance;
  final bool isRecommended;
  final Set<String> tags;
  final Place? originPlace;
  final Place? destinationPlace;
  final List<LatLng>? geometry;
  final Map<String, double>? faresByPassengerType;
  final FareRange? fareRange;
  final DateTime? departureTime;
  final int waitingMinutes;
  final bool headwayEstimateAvailable;
  final String? dataSource;
  final bool durationAvailable;

  int get totalMinutes => estimatedMinutes;
  int get durationBreakdownMinutes => totalRouteDurationMinutes(legs);
  int get walkingMinutes => legs
      .where((leg) => leg.transportMode == 'Walk')
      .fold(0, (total, leg) => total + leg.durationMinutes);
  int get ridingMinutes => legs
      .where((leg) => leg.transportMode != 'Walk')
      .fold(0, (total, leg) => total + leg.durationMinutes);
  int get initialWaitingMinutes {
    for (final leg in legs) {
      if (leg.transportMode != 'Walk') return leg.waitMinutes ?? 0;
    }
    return 0;
  }

  int get transferWaitingMinutes {
    var transitLegCount = 0;
    var total = 0;
    for (final leg in legs) {
      if (leg.transportMode == 'Walk') continue;
      if (transitLegCount > 0) total += leg.waitMinutes ?? 0;
      transitLegCount++;
    }
    return total;
  }

  int get walkMeters => walkingDistance;
  List<Segment> get segments => legs;
  List<LatLng> get path =>
      geometry ??
      [for (final leg in legs) ...leg.path.skip(leg.path.isNotEmpty ? 1 : 0)];
  int get distanceMeters =>
      legs.fold<int>(0, (total, leg) => total + leg.distanceMeters);
  Map<String, double> get farePerPassengerType =>
      faresByPassengerType ?? {'Regular': totalFare};

  double? fareForPassenger(String passenger) => farePerPassengerType[passenger];

  FareRange? fareRangeForPassenger(String passenger) {
    final regularRange = fareRange;
    if (regularRange == null || !regularRange.hasAmountRange) return null;
    if (passenger == 'Regular') return regularRange;

    final directRange = regularRange.forPassenger(passenger);
    if (directRange != null) return directRange;

    final passengerKey = switch (passenger) {
      'Student' => 'student',
      'Senior' || 'PWD / Senior' || 'PWD / Senior Citizen' => 'senior',
      'PWD' => 'pwd',
      _ => null,
    };
    if (passengerKey == null) return null;

    var minimum = 0.0;
    var maximum = 0.0;
    var transitLegCount = 0;
    final legFareBases = <Map<String, Object?>>[];
    for (final leg in legs) {
      if (leg.transportMode == 'Walk') continue;
      transitLegCount++;
      final discountedRange = leg.fareQuote?.fareRange?.forPassenger(passenger);
      if (discountedRange?.hasAmountRange == true) {
        minimum += discountedRange!.minimum!;
        maximum += discountedRange.maximum!;
        legFareBases.add({'fare_basis': discountedRange.fareBasis});
        continue;
      }

      final exactFare = leg.fareForPassenger(passenger);
      if (exactFare == null || !exactFare.isFinite || exactFare < 0) {
        return null;
      }
      minimum += exactFare;
      maximum += exactFare;
      legFareBases.add({
        'exact_fare': exactFare,
        'source': leg.fareQuote?.source,
        'effective_date': leg.fareQuote?.effectiveDate,
        'verification_status': leg.fareQuote?.verificationStatus,
      });
    }
    if (transitLegCount == 0) return null;

    return FareRange(
      currency: regularRange.currency,
      minimum: minimum,
      maximum: maximum,
      status: regularRange.status,
      fareBasis: {
        'passenger': passengerKey,
        'discounts_included': true,
        'legs': legFareBases,
      },
      distanceSource: regularRange.distanceSource,
      distanceStatus: regularRange.distanceStatus,
      availabilityReasons: regularRange.availabilityReasons,
      assumptions: regularRange.assumptions,
      fractionalDistanceMethod: regularRange.fractionalDistanceMethod,
      note: regularRange.note,
    );
  }

  String get summary => legs.map((leg) => leg.transportMode).join(' • ');
  bool get hasUnconfirmedLateNightService =>
      legs.any((leg) => leg.serviceStatus == 'late_night_unconfirmed');

  DateTime get arrivalTime =>
      (departureTime ?? DateTime.now()).add(Duration(minutes: totalMinutes));

  String get departureTimeLabel => _formatTime(departureTime ?? DateTime.now());

  String get arrivalTimeLabel {
    if (!durationAvailable) return 'Unavailable';
    final arrival = arrivalTime;
    final hour = arrival.hour % 12 == 0 ? 12 : arrival.hour % 12;
    final minute = arrival.minute.toString().padLeft(2, '0');
    final period = arrival.hour < 12 ? 'AM' : 'PM';
    return '$hour:$minute $period';
  }

  List<RouteStep> get steps {
    final result = <RouteStep>[];
    var transitLegCount = 0;
    for (var index = 0; index < legs.length; index++) {
      final segment = legs[index];
      final nextSegment = index + 1 < legs.length ? legs[index + 1] : null;
      if (segment.transportMode == 'Walk') {
        result.add(
          RouteStep(
            kind: RouteStepKind.walking,
            segmentIndex: index,
            title: index == 0
                ? 'Walk from ${segment.startName}'
                : 'Walk to ${segment.endName}',
            instructions: segment.instructions,
            durationMinutes: segment.durationMinutes,
            distanceMeters: segment.distanceMeters,
          ),
        );
        continue;
      }
      if (segment.waitMinutes case final wait? when wait > 0) {
        final isTransferWait = transitLegCount > 0;
        result.add(
          RouteStep(
            kind: RouteStepKind.waiting,
            segmentIndex: index,
            title: isTransferWait
                ? 'Wait to transfer to ${segment.transportMode}'
                : 'Wait to board ${segment.transportMode}',
            instructions: isTransferWait
                ? 'Estimated wait after changing routes.'
                : 'Estimated wait before the first ride.',
            durationMinutes: wait,
          ),
        );
      }
      transitLegCount++;
      result
        ..add(
          RouteStep(
            kind: RouteStepKind.boarding,
            segmentIndex: index,
            title: 'Board ${segment.transportMode} at ${segment.startName}',
            instructions: segment.routeName,
            durationMinutes: 0,
          ),
        )
        ..add(
          RouteStep(
            kind: RouteStepKind.riding,
            segmentIndex: index,
            title: 'Ride ${segment.transportMode}',
            instructions: segment.instructions,
            durationMinutes: segment.durationMinutes,
          ),
        );
      if (nextSegment == null) {
        result.add(
          RouteStep(
            kind: RouteStepKind.alighting,
            segmentIndex: index,
            title: 'Alight at ${segment.endName}',
            instructions:
                'Continue to ${destinationPlace?.name ?? segment.endName}.',
            durationMinutes: 0,
          ),
        );
      } else if (nextSegment.transportMode != 'Walk') {
        result.add(
          RouteStep(
            kind: RouteStepKind.transfer,
            segmentIndex: index,
            title: 'Transfer at ${segment.endName}',
            instructions:
                'Board ${nextSegment.transportMode}. '
                'Estimated waiting is shown separately; additional transfer '
                'walking or station time is not estimated.',
            durationMinutes: 0,
          ),
        );
      } else {
        result.add(
          RouteStep(
            kind: RouteStepKind.alighting,
            segmentIndex: index,
            title: 'Alight at ${segment.endName}',
            instructions: 'Continue on foot.',
            durationMinutes: 0,
          ),
        );
      }
    }
    return List.unmodifiable(result);
  }

  RouteOption copyWith({
    String? id,
    String? label,
    String? title,
    List<Segment>? legs,
    List<LatLng>? geometry,
    FareRange? fareRange,
    bool? isRecommended,
    Set<String>? tags,
    bool? durationAvailable,
    int? estimatedMinutes,
    int? walkingDistance,
  }) => RouteOption(
    id: id ?? this.id,
    label: label ?? this.label,
    title: title ?? this.title,
    legs: legs ?? this.legs,
    estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
    totalFare: totalFare,
    transfers: transfers,
    walkingDistance: walkingDistance ?? this.walkingDistance,
    isRecommended: isRecommended ?? this.isRecommended,
    tags: tags ?? this.tags,
    originPlace: originPlace,
    destinationPlace: destinationPlace,
    geometry: geometry ?? this.geometry,
    faresByPassengerType: faresByPassengerType,
    fareRange: fareRange ?? this.fareRange,
    departureTime: departureTime,
    waitingMinutes: waitingMinutes,
    headwayEstimateAvailable: headwayEstimateAvailable,
    dataSource: dataSource,
    durationAvailable: durationAvailable ?? this.durationAvailable,
  );
}

typedef DemoRoute = RouteOption;

List<RouteOption> generateMockRoutes({
  required Place origin,
  required Place destination,
  required double maximumWalkingDistance,
  DateTime? departureTime,
}) {
  if (!_insideManila(origin.location) || !_insideManila(destination.location)) {
    return const [];
  }
  final distanceMeters = const Distance().as(
    LengthUnit.Meter,
    origin.location,
    destination.location,
  );
  if (origin.id == destination.id || distanceMeters < 10) return const [];

  final distanceKm = distanceMeters / 1000;
  final maxWalk = maximumWalkingDistance.isFinite
      ? math.max(0, maximumWalkingDistance.round())
      : 0;
  int walking(double proportion) =>
      math.min(maxWalk, (distanceMeters * proportion).round());
  final lrtWalk = walking(0.06);
  final jeepWalk = walking(0.025);
  final busWalk = walking(0.04);
  final eJeepWalk = walking(0.02);

  return [
    _buildRoute(
      id: 'sample-lrt1',
      title: 'LRT-1 + walk',
      origin: origin,
      destination: destination,
      modes: const ['LRT-1'],
      walkMeters: lrtWalk,
      totalMinutes:
          math.max(7, (distanceKm * 2.7 + 7).round()) + (lrtWalk / 75).ceil(),
      totalFare: 22 + distanceKm * 2.0,
      transfers: 0,
      departureTime: departureTime,
      variation: 0.00024,
    ),
    _buildRoute(
      id: 'sample-jeepney',
      title: 'Direct jeepney',
      origin: origin,
      destination: destination,
      modes: const ['Jeepney'],
      walkMeters: jeepWalk,
      totalMinutes:
          math.max(11, (distanceKm * 5.2 + 9).round()) + (jeepWalk / 75).ceil(),
      totalFare: 12 + distanceKm * 1.2,
      transfers: 0,
      departureTime: departureTime,
      variation: -0.00020,
    ),
    _buildRoute(
      id: 'sample-bus-jeepney',
      title: 'City bus + jeepney',
      origin: origin,
      destination: destination,
      modes: const ['City bus (PUB)', 'Jeepney'],
      walkMeters: busWalk,
      totalMinutes:
          math.max(13, (distanceKm * 4.0 + 10).round()) + (busWalk / 75).ceil(),
      totalFare: 20 + distanceKm * 1.6,
      transfers: 1,
      departureTime: departureTime,
      variation: 0.00033,
    ),
    _buildRoute(
      id: 'sample-ejeep',
      title: 'E-jeep + short walk',
      origin: origin,
      destination: destination,
      modes: const ['E-jeep'],
      walkMeters: eJeepWalk,
      totalMinutes:
          math.max(10, (distanceKm * 4.3 + 8).round()) +
          (eJeepWalk / 75).ceil(),
      totalFare: 14 + distanceKm * 1.3,
      transfers: 0,
      departureTime: departureTime,
      variation: -0.00031,
    ),
  ];
}

List<RouteOption> rankRoutes(
  List<RouteOption> candidates, {
  required String passengerType,
}) {
  if (candidates.isEmpty) return const [];
  final fastest = candidates.reduce((a, b) {
    if (a.totalMinutes != b.totalMinutes) {
      return a.totalMinutes < b.totalMinutes ? a : b;
    }
    return a.transfers <= b.transfers ? a : b;
  });
  final cheapest = candidates.reduce((a, b) {
    final aFare = _fareFor(a, passengerType);
    final bFare = _fareFor(b, passengerType);
    if (aFare != bFare) return aFare < bFare ? a : b;
    return a.totalMinutes <= b.totalMinutes ? a : b;
  });
  final minTime = candidates
      .map((route) => route.totalMinutes)
      .reduce(math.min);
  final maxTime = candidates
      .map((route) => route.totalMinutes)
      .reduce(math.max);
  final minFare = candidates
      .map((route) => _fareFor(route, passengerType))
      .reduce(math.min);
  final maxFare = candidates
      .map((route) => _fareFor(route, passengerType))
      .reduce(math.max);
  final minTransfers = candidates
      .map((route) => route.transfers)
      .reduce(math.min);
  final maxTransfers = candidates
      .map((route) => route.transfers)
      .reduce(math.max);
  final minWalk = candidates
      .map((route) => route.walkingDistance)
      .reduce(math.min);
  final maxWalk = candidates
      .map((route) => route.walkingDistance)
      .reduce(math.max);
  double normalize(num value, num minValue, num maxValue) =>
      maxValue == minValue ? 0 : (value - minValue) / (maxValue - minValue);
  double score(RouteOption route) =>
      0.4 * normalize(route.totalMinutes, minTime, maxTime) +
      0.3 * normalize(_fareFor(route, passengerType), minFare, maxFare) +
      0.2 * normalize(route.transfers, minTransfers, maxTransfers) +
      0.1 * normalize(route.walkingDistance, minWalk, maxWalk);
  final optimal = candidates.reduce((a, b) => score(a) <= score(b) ? a : b);

  final winners = <(RouteOption route, String badge)>[
    (optimal, 'Optimal'),
    (fastest, 'Fastest'),
    (cheapest, 'Cheapest'),
  ];
  final rankingsByRouteId = <String, Set<String>>{};
  for (final (route, ranking) in winners) {
    rankingsByRouteId.putIfAbsent(route.id, () => {}).add(ranking);
  }
  return [
    for (final route in candidates)
      if (rankingsByRouteId[route.id] case final rankings?)
        route.copyWith(
          label: const [
            'Optimal',
            'Fastest',
            'Cheapest',
          ].firstWhere(rankings.contains),
          isRecommended: rankings.contains('Optimal'),
          tags: Set.unmodifiable({...route.tags, ...rankings}),
        ),
  ];
}

RouteOption _buildRoute({
  required String id,
  required String title,
  required Place origin,
  required Place destination,
  required List<String> modes,
  required int walkMeters,
  required int totalMinutes,
  required double totalFare,
  required int transfers,
  required DateTime? departureTime,
  required double variation,
}) {
  final routeFare = _wholeFare(totalFare);
  final start = origin.location;
  final end = destination.location;
  final totalDistance = const Distance().as(LengthUnit.Meter, start, end);
  final startWalk = walkMeters ~/ 2;
  final endWalk = walkMeters - startWalk;
  final startProgress = totalDistance <= 0 ? 0.0 : startWalk / totalDistance;
  final endProgress = totalDistance <= 0 ? 1.0 : 1.0 - endWalk / totalDistance;
  final boarding = _interpolate(start, end, startProgress);
  final alighting = _interpolate(start, end, endProgress);
  final walkMinutes = (startWalk / 75).ceil() + (endWalk / 75).ceil();
  final rideMinutes = math.max(modes.length, totalMinutes - walkMinutes);
  final rideDistances = <double>[];
  if (modes.length == 1) {
    rideDistances.add(1);
  } else {
    rideDistances
      ..add(0.56)
      ..add(0.44);
  }
  final rideTotalDistance = const Distance().as(
    LengthUnit.Meter,
    boarding,
    alighting,
  );
  final segments = <Segment>[];
  final rideFares = <double>[];
  var remainingFare = routeFare;
  for (var index = 0; index < modes.length; index++) {
    final allocatedFare = index == modes.length - 1
        ? remainingFare
        : math.max(1, _wholeFare(routeFare * rideDistances[index])).toDouble();
    rideFares.add(allocatedFare);
    remainingFare -= allocatedFare;
  }
  final boardingStop = _boardingStopName(origin);
  final alightingStop = _alightingStopName(destination);
  if (startWalk > 0) {
    segments.add(
      _segment(
        mode: 'Walk',
        routeName: 'Walk to transit',
        startName: origin.name,
        endName: boardingStop,
        duration: (startWalk / 75).ceil(),
        distance: startWalk,
        fare: 0,
        path: _streetPath(start, boarding, variation),
        originPlace: origin,
        destinationPlace: destination,
        instructions: 'Walk to $boardingStop.',
      ),
    );
  }
  for (var index = 0; index < modes.length; index++) {
    final mode = modes[index];
    final startProgress = rideDistances
        .take(index)
        .fold<double>(0, (total, progress) => total + progress);
    final endProgress = startProgress + rideDistances[index];
    final from = _interpolate(boarding, alighting, startProgress);
    final to = _interpolate(boarding, alighting, endProgress);
    final partDistance = rideTotalDistance * rideDistances[index];
    final segmentFare = rideFares[index];
    final segmentMinutes = index == modes.length - 1
        ? rideMinutes -
              segments
                  .where((segment) => segment.transportMode != 'Walk')
                  .fold<int>(0, (sum, segment) => sum + segment.durationMinutes)
        : (rideMinutes * rideDistances[index]).round();
    segments.add(
      _segment(
        mode: mode,
        routeName: _routeName(origin, destination),
        startName: index == 0
            ? startWalk > 0
                  ? boardingStop
                  : origin.name
            : _transferStopName(origin, destination),
        endName: index == modes.length - 1
            ? endWalk > 0
                  ? alightingStop
                  : destination.name
            : _transferStopName(origin, destination),
        duration: segmentMinutes,
        distance: partDistance.round(),
        fare: segmentFare,
        path: _streetPath(from, to, variation * (index.isEven ? 1 : -1)),
        originPlace: origin,
        destinationPlace: destination,
        stops: math.max(1, (partDistance / 650).round()),
        instructions: 'Continue toward ${destination.area}.',
      ),
    );
  }
  if (endWalk > 0) {
    segments.add(
      _segment(
        mode: 'Walk',
        routeName: 'Walk to destination',
        startName: alightingStop,
        endName: destination.name,
        duration: (endWalk / 75).ceil(),
        distance: endWalk,
        fare: 0,
        path: _streetPath(alighting, end, -variation),
        originPlace: origin,
        destinationPlace: destination,
        instructions: 'Walk to ${destination.name}.',
      ),
    );
  }
  final path = _joinPaths(segments);
  final regularFare = routeFare;
  return RouteOption(
    id: id,
    label: 'Sample data',
    title: title,
    legs: segments,
    estimatedMinutes: totalMinutes,
    totalFare: regularFare,
    transfers: transfers,
    walkingDistance: walkMeters,
    isRecommended: false,
    tags: const {'Sample data'},
    originPlace: origin,
    destinationPlace: destination,
    geometry: path,
    faresByPassengerType: {'Regular': regularFare},
    departureTime: departureTime,
  );
}

Segment _segment({
  required String mode,
  required String routeName,
  required String startName,
  required String endName,
  required int duration,
  required int distance,
  required double fare,
  required List<LatLng> path,
  required Place originPlace,
  required Place destinationPlace,
  required String instructions,
  int? stops,
}) => Segment(
  transportMode: mode,
  origin: startName,
  destination: endName,
  direction: instructions,
  estimatedMinutes: duration,
  fare: fare,
  originPlace: originPlace,
  destinationPlace: destinationPlace,
  stops: stops,
  walkingDistance: mode == 'Walk' ? distance : null,
  geometry: path,
  routeName: routeName,
  startName: startName,
  endName: endName,
  distanceMeters: distance,
  instructions: instructions,
);

List<LatLng> _streetPath(LatLng start, LatLng end, double offsetDegrees) {
  final middleLat = (start.latitude + end.latitude) / 2;
  final cosLat = math.cos(middleLat * math.pi / 180).abs();
  final latDelta = end.latitude - start.latitude;
  final lngDelta = end.longitude - start.longitude;
  final length = math.sqrt(latDelta * latDelta + lngDelta * lngDelta);
  if (length == 0) return [start, end];
  final offsetLimit = math.min(length * 0.08, offsetDegrees.abs());
  final scale = offsetDegrees.isNegative ? -1 : 1;
  final perpendicularLat = -lngDelta / length * offsetLimit * scale;
  final perpendicularLng =
      latDelta /
      length *
      (cosLat < 0.1 ? offsetLimit : offsetLimit / cosLat) *
      scale;
  return [
    start,
    LatLng(
      start.latitude + latDelta * 0.32 + perpendicularLat,
      start.longitude + lngDelta * 0.32 + perpendicularLng,
    ),
    LatLng(
      start.latitude + latDelta * 0.72 - perpendicularLat,
      start.longitude + lngDelta * 0.72 - perpendicularLng,
    ),
    end,
  ];
}

LatLng _interpolate(LatLng start, LatLng end, double progress) => LatLng(
  start.latitude + (end.latitude - start.latitude) * progress,
  start.longitude + (end.longitude - start.longitude) * progress,
);

String _routeName(Place origin, Place destination) =>
    '${origin.area}–${destination.area}';

String _boardingStopName(Place origin) => '${origin.area} stop';

String _alightingStopName(Place destination) => '${destination.area} stop';

String _transferStopName(Place origin, Place destination) =>
    '${origin.area}–${destination.area} stop';

List<LatLng> _joinPaths(List<Segment> segments) {
  final result = <LatLng>[];
  for (final segment in segments) {
    for (final point in segment.path) {
      if (result.isEmpty || result.last != point) result.add(point);
    }
  }
  return result;
}

bool _insideManila(LatLng point) =>
    point.latitude >= 14.5 &&
    point.latitude <= 14.75 &&
    point.longitude >= 120.9 &&
    point.longitude <= 121.05;

double _fareFor(RouteOption route, String passengerType) =>
    route.farePerPassengerType[passengerType] ??
    route.farePerPassengerType['Regular'] ??
    route.totalFare;

double _wholeFare(double amount) => amount.roundToDouble();

String _formatTime(DateTime time) {
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  final minute = time.minute.toString().padLeft(2, '0');
  final period = time.hour < 12 ? 'AM' : 'PM';
  return '$hour:$minute $period';
}
