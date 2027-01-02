import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import 'mock_routes.dart';
import 'place_repository.dart';
import 'transit_fare_rules.dart';

class TransitDataException implements Exception {
  const TransitDataException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LocalGtfsPlanner {
  LocalGtfsPlanner._(this._stops, List<_RoutePattern> patterns, this._fareRules)
    : _patternsByStop = _indexPatterns(patterns);

  static const dataSource = 'Sakay.ph / DOTC GTFS (2013–2015)';
  static const _maximumShapeStopDistanceMeters = 200.0;
  static const _maximumShapeSegmentDistanceMeters = 5000.0;
  static const maximumSnapDistanceMeters = int.fromEnvironment(
    'QUICKROUTE_MAX_SNAP_DISTANCE_METERS',
    defaultValue: 1000,
  );
  static const _assetPaths = {
    'stops': 'docs/data/gtfs/stops.txt',
    'routes': 'docs/data/gtfs/routes.txt',
    'trips': 'docs/data/gtfs/trips.txt',
    'stopTimes': 'docs/data/gtfs/stop_times.txt',
    'frequencies': 'docs/data/gtfs/frequencies.txt',
    'shapes': 'docs/data/gtfs/shapes.txt',
    'calendar': 'docs/data/gtfs/calendar.txt',
    'agency': 'docs/data/gtfs/agency.txt',
    'feedInfo': 'docs/data/gtfs/feed_info.txt',
    'routeModes': 'docs/data/reference/route_modes.csv',
    'fares': 'docs/data/reference/fare_config.json',
  };

  final Map<String, _GtfsStop> _stops;
  final TransitFareRules _fareRules;
  final Map<String, List<_RoutePattern>> _patternsByStop;
  final Map<
    (double, double, double, String),
    List<({_GtfsStop stop, int distanceMeters})>
  >
  _nearbyStopCache = {};

  int nearestStopDistanceMeters(LatLng point) {
    var nearestDistance = double.infinity;
    for (final stop in _stops.values) {
      final distance = const Distance().as(
        LengthUnit.Meter,
        point,
        stop.location,
      );
      if (distance < nearestDistance) nearestDistance = distance;
    }
    return nearestDistance.round();
  }

  List<Place> get railStations => List.unmodifiable(
    _stops.values
        .where((stop) => stop.name.toLowerCase().endsWith('lrt'))
        .map(
          (stop) => Place(
            id: 'gtfs-${stop.id}',
            name: stop.name.replaceFirst(
              RegExp(r'\s+LRT$', caseSensitive: false),
              '',
            ),
            area: 'Manila',
            type: PlaceType.station,
            location: stop.location,
            transportModes: const ['LRT'],
          ),
        ),
  );

  static Future<LocalGtfsPlanner> loadFromAssets({AssetBundle? bundle}) async {
    try {
      final assetBundle = bundle ?? rootBundle;
      final entries = _assetPaths.entries.toList(growable: false);
      final contents = await Future.wait(
        entries.map((entry) => assetBundle.loadString(entry.value)),
      );
      final values = <String, String>{
        for (var index = 0; index < entries.length; index++)
          entries[index].key: contents[index],
      };
      return await compute(
        _parsePlannerAssets,
        values,
        debugLabel: 'parse local GTFS assets',
      );
    } on FlutterError catch (error) {
      throw TransitDataException(
        'Local transit data could not be loaded: ${error.message}',
      );
    } on FormatException catch (error) {
      throw TransitDataException('Local transit data is invalid: $error');
    }
  }

  factory LocalGtfsPlanner.fromCsvTexts({
    required String stops,
    required String routes,
    required String trips,
    required String stopTimes,
    required String frequencies,
    String shapes = '',
    String calendar = '',
    String agency = '',
    String feedInfo = '',
    required String routeModes,
    required String fareConfig,
  }) {
    final stopsById = <String, _GtfsStop>{};
    for (final row in _csvRecords(stops, 'stops.txt')) {
      final id = _required(row, 'stop_id', 'stops.txt');
      final name = _required(row, 'stop_name', 'stops.txt');
      final latitude = _decimal(row, 'stop_lat', 'stops.txt');
      final longitude = _decimal(row, 'stop_lon', 'stops.txt');
      if (latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        throw const FormatException('GTFS stop coordinates are out of range.');
      }
      if (stopsById.containsKey(id)) {
        throw FormatException('GTFS has duplicate stop_id "$id".');
      }
      stopsById[id] = _GtfsStop(
        id: id,
        name: name,
        location: LatLng(latitude, longitude),
      );
    }

    final routeModeRows = _csvRecords(
      routeModes,
      'route_modes.csv',
      allowMissingTrailingFields: true,
    );
    final modeByRoute = {
      for (final row in routeModeRows)
        _required(row, 'route_id', 'route_modes.csv'): _displayMode(
          _required(row, 'mode', 'route_modes.csv'),
        ),
    };
    final fareClassByRoute = {
      for (final row in routeModeRows)
        _required(row, 'route_id', 'route_modes.csv'): _fareClass(
          row['fare_class'] ?? '',
        ),
    };
    final routesById = <String, _GtfsRoute>{};
    for (final row in _csvRecords(routes, 'routes.txt')) {
      final id = _required(row, 'route_id', 'routes.txt');
      final mode = modeByRoute[id];
      if (mode == null) {
        throw FormatException('GTFS route "$id" has no route-mode mapping.');
      }
      final fareClass = fareClassByRoute[id];
      if (fareClass != null &&
          !TransitFareRules.isFareClassCompatible(mode, fareClass)) {
        throw FormatException(
          'GTFS route "$id" has a fare class incompatible with its mode.',
        );
      }
      routesById[id] = _GtfsRoute(
        id: id,
        shortName: _required(row, 'route_short_name', 'routes.txt'),
        longName: _required(row, 'route_long_name', 'routes.txt'),
        mode: mode,
        fareClass: fareClass,
      );
    }

    final shapeRowsById = <String, List<(int, LatLng)>>{};
    final invalidShapeIds = <String>{};
    if (shapes.trim().isNotEmpty) {
      for (final row in _csvRecords(shapes, 'shapes.txt')) {
        final shapeId = _required(row, 'shape_id', 'shapes.txt');
        try {
          final sequence = _integer(row, 'shape_pt_sequence', 'shapes.txt');
          final latitude = _decimal(row, 'shape_pt_lat', 'shapes.txt');
          final longitude = _decimal(row, 'shape_pt_lon', 'shapes.txt');
          if (latitude < -90 ||
              latitude > 90 ||
              longitude < -180 ||
              longitude > 180) {
            invalidShapeIds.add(shapeId);
            continue;
          }
          shapeRowsById.putIfAbsent(shapeId, () => []).add((
            sequence,
            LatLng(latitude, longitude),
          ));
        } on FormatException {
          invalidShapeIds.add(shapeId);
        }
      }
    }
    final shapePointsById = <String, List<LatLng>>{};
    for (final entry in shapeRowsById.entries) {
      final points = entry.value..sort((a, b) => a.$1.compareTo(b.$1));
      if (invalidShapeIds.contains(entry.key) ||
          points.length < 2 ||
          points.map((point) => point.$1).toSet().length != points.length) {
        continue;
      }
      shapePointsById[entry.key] = [for (final point in points) point.$2];
    }

    final serviceCalendars = <String, _ServiceCalendar>{};
    if (calendar.trim().isNotEmpty) {
      for (final row in _csvRecords(calendar, 'calendar.txt')) {
        final serviceId = _required(row, 'service_id', 'calendar.txt');
        if (serviceCalendars.containsKey(serviceId)) {
          throw FormatException(
            'calendar.txt has duplicate service_id "$serviceId".',
          );
        }
        serviceCalendars[serviceId] = _ServiceCalendar.fromRow(row);
      }
    }

    final routeByTrip = <String, _GtfsRoute>{};
    final shapeByTrip = <String, String>{};
    final serviceByTrip = <String, String>{};
    for (final row in _csvRecords(trips, 'trips.txt')) {
      final tripId = _required(row, 'trip_id', 'trips.txt');
      final routeId = _required(row, 'route_id', 'trips.txt');
      final route = routesById[routeId];
      if (route == null || routeByTrip.containsKey(tripId)) {
        throw FormatException('GTFS trip "$tripId" has an invalid route.');
      }
      routeByTrip[tripId] = route;
      final shapeId = row['shape_id']?.trim();
      if (shapeId != null && shapeId.isNotEmpty) {
        shapeByTrip[tripId] = shapeId;
      }
      final serviceId = row['service_id']?.trim();
      if (serviceId != null && serviceId.isNotEmpty) {
        if (serviceCalendars.isNotEmpty &&
            !serviceCalendars.containsKey(serviceId)) {
          throw FormatException(
            'GTFS trip "$tripId" references unknown service "$serviceId".',
          );
        }
        serviceByTrip[tripId] = serviceId;
      }
    }

    final stopTimesByTrip = <String, List<_GtfsStopTime>>{};
    for (final row in _csvRecords(stopTimes, 'stop_times.txt')) {
      final tripId = _required(row, 'trip_id', 'stop_times.txt');
      final stopId = _required(row, 'stop_id', 'stop_times.txt');
      if (!routeByTrip.containsKey(tripId) || !stopsById.containsKey(stopId)) {
        throw FormatException(
          'GTFS stop time references an unknown trip or stop: "$tripId".',
        );
      }
      stopTimesByTrip
          .putIfAbsent(tripId, () => [])
          .add(
            _GtfsStopTime(
              sequence: _integer(row, 'stop_sequence', 'stop_times.txt'),
              stopId: stopId,
              arrivalSeconds: _serviceSeconds(
                _required(row, 'arrival_time', 'stop_times.txt'),
              ),
              departureSeconds: _serviceSeconds(
                _required(row, 'departure_time', 'stop_times.txt'),
              ),
            ),
          );
    }

    final headwaysByTrip = <String, List<_GtfsFrequency>>{};
    for (final row in _csvRecords(frequencies, 'frequencies.txt')) {
      final tripId = _required(row, 'trip_id', 'frequencies.txt');
      final headway = _integer(row, 'headway_secs', 'frequencies.txt');
      final startTime = _serviceSeconds(
        _required(row, 'start_time', 'frequencies.txt'),
      );
      final endTime = _serviceSeconds(
        _required(row, 'end_time', 'frequencies.txt'),
      );
      if (!routeByTrip.containsKey(tripId) ||
          headway <= 0 ||
          startTime >= endTime) {
        throw FormatException('GTFS has an invalid frequency for "$tripId".');
      }
      headwaysByTrip
          .putIfAbsent(tripId, () => [])
          .add(
            _GtfsFrequency(
              startSeconds: startTime,
              endSeconds: endTime,
              headwaySeconds: headway,
            ),
          );
    }

    final patternsByKey = <String, _RoutePattern>{};
    for (final entry in stopTimesByTrip.entries) {
      final tripTimes = entry.value
        ..sort((a, b) => a.sequence.compareTo(b.sequence));
      if (tripTimes.map((value) => value.sequence).toSet().length !=
          tripTimes.length) {
        throw FormatException(
          'GTFS trip "${entry.key}" has duplicate stop_sequence values.',
        );
      }
      if (tripTimes.length < 2) continue;
      final stopIds = tripTimes.map((value) => value.stopId).toList();
      final route = routeByTrip[entry.key]!;
      final key = '${route.id}|${stopIds.join('|')}';
      final pattern = patternsByKey.putIfAbsent(
        key,
        () => _RoutePattern(
          route: route,
          stopIds: List.unmodifiable(stopIds),
          shapePointsById: shapePointsById,
          serviceCalendars: serviceCalendars,
        ),
      );
      pattern.trips.add(
        _GtfsTripPattern(
          tripId: entry.key,
          times: List.unmodifiable(tripTimes),
          frequencies: List.unmodifiable(headwaysByTrip[entry.key] ?? const []),
          shapeId: shapeByTrip[entry.key],
          serviceId: serviceByTrip[entry.key],
        ),
      );
    }
    if (patternsByKey.isEmpty) {
      throw const FormatException('GTFS has no usable stop-time patterns.');
    }
    return LocalGtfsPlanner._(
      Map.unmodifiable(stopsById),
      List.unmodifiable(patternsByKey.values),
      TransitFareRules.fromJson(fareConfig),
    );
  }

  List<RouteOption> plan({
    required Place origin,
    required Place destination,
    required double maximumWalkingDistance,
    required DateTime departureTime,
    required Set<String> allowedModes,
  }) {
    if (!maximumWalkingDistance.isFinite || maximumWalkingDistance < 0) {
      return const [];
    }
    final starts = _nearbyStops(
      origin.location,
      maximumWalkingDistance,
      allowedModes,
    );
    final ends = _nearbyStops(
      destination.location,
      maximumWalkingDistance,
      allowedModes,
    );
    if (starts.isEmpty || ends.isEmpty) return const [];

    final destinationsByPattern =
        <
          _RoutePattern,
          List<({_GtfsStop stop, int distanceMeters, int index})>
        >{};
    for (final endEntry in ends) {
      for (final pattern
          in _patternsByStop[endEntry.stop.id] ?? const <_RoutePattern>[]) {
        for (final index in pattern.indicesOf(endEntry.stop.id)) {
          destinationsByPattern.putIfAbsent(pattern, () => []).add((
            stop: endEntry.stop,
            distanceMeters: endEntry.distanceMeters,
            index: index,
          ));
        }
      }
    }

    final candidatesBySignature = <String, _Itinerary>{};
    var hasSimplerItinerary = false;

    void addCandidate(
      _GtfsStop start,
      _GtfsStop end,
      int accessWalk,
      int egressWalk,
      List<_RideSlice> rides,
    ) {
      if (rides.isEmpty || accessWalk + egressWalk > maximumWalkingDistance) {
        return;
      }
      final signature = rides
          .map(
            (ride) =>
                '${ride.pattern.route.id}:'
                '${ride.pattern.stopIds[ride.boardingIndex]}>'
                '${ride.pattern.stopIds[ride.alightingIndex]}',
          )
          .join('|');
      final candidate = _Itinerary(
        originStop: start,
        destinationStop: end,
        accessWalkMeters: accessWalk,
        egressWalkMeters: egressWalk,
        rides: List.unmodifiable(rides),
      );
      final previous = candidatesBySignature[signature];
      if (previous == null ||
          candidate.accessWalkMeters + candidate.egressWalkMeters <
              previous.accessWalkMeters + previous.egressWalkMeters) {
        candidatesBySignature[signature] = candidate;
      }
      if (rides.length < 3) hasSimplerItinerary = true;
    }

    for (final startEntry in starts) {
      for (final endEntry in ends) {
        if (startEntry.stop.id == endEntry.stop.id) continue;
        for (final pattern
            in _patternsByStop[startEntry.stop.id] ?? const <_RoutePattern>[]) {
          if (!allowedModes.contains(pattern.route.mode) ||
              !pattern.isActiveOn(departureTime)) {
            continue;
          }
          for (final startIndex in pattern.indicesOf(startEntry.stop.id)) {
            if (!pattern.hasServiceAt(departureTime, startIndex)) continue;
            for (final endIndex in pattern.indicesOf(endEntry.stop.id)) {
              if (endIndex <= startIndex) continue;
              addCandidate(
                startEntry.stop,
                endEntry.stop,
                startEntry.distanceMeters,
                endEntry.distanceMeters,
                [_RideSlice(pattern, startIndex, endIndex)],
              );
            }
          }
        }
      }
    }

    for (final startEntry in starts) {
      for (final firstPattern
          in _patternsByStop[startEntry.stop.id] ?? const <_RoutePattern>[]) {
        if (!allowedModes.contains(firstPattern.route.mode) ||
            !firstPattern.isActiveOn(departureTime)) {
          continue;
        }
        for (final startIndex in firstPattern.indicesOf(startEntry.stop.id)) {
          if (!firstPattern.hasServiceAt(departureTime, startIndex)) continue;
          for (
            var transferIndex = startIndex + 1;
            transferIndex < firstPattern.stopIds.length;
            transferIndex++
          ) {
            final transferId = firstPattern.stopIds[transferIndex];
            final firstDuration = firstPattern.durationMinutes(
              startIndex,
              transferIndex,
              departureTime,
            );
            final firstWait = firstPattern.waitingMinutesAt(
              departureTime,
              startIndex,
            );
            final transferTime = departureTime.add(
              Duration(minutes: (firstDuration ?? 0) + (firstWait ?? 0)),
            );
            for (final secondPattern
                in _patternsByStop[transferId] ?? const <_RoutePattern>[]) {
              if (!allowedModes.contains(secondPattern.route.mode) ||
                  secondPattern.route.id == firstPattern.route.id ||
                  !secondPattern.isActiveOn(transferTime)) {
                continue;
              }
              for (final endEntry in ends) {
                if (endEntry.stop.id == transferId) continue;
                for (final secondStart in secondPattern.indicesOf(transferId)) {
                  if (!secondPattern.hasServiceAt(transferTime, secondStart)) {
                    continue;
                  }
                  for (final destinationIndex in secondPattern.indicesOf(
                    endEntry.stop.id,
                  )) {
                    if (destinationIndex <= secondStart) continue;
                    addCandidate(
                      startEntry.stop,
                      endEntry.stop,
                      startEntry.distanceMeters,
                      endEntry.distanceMeters,
                      [
                        _RideSlice(firstPattern, startIndex, transferIndex),
                        _RideSlice(
                          secondPattern,
                          secondStart,
                          destinationIndex,
                        ),
                      ],
                    );
                  }

                  if (hasSimplerItinerary) continue;
                  for (
                    var secondTransferIndex = secondStart + 1;
                    secondTransferIndex < secondPattern.stopIds.length;
                    secondTransferIndex++
                  ) {
                    final secondTransferId =
                        secondPattern.stopIds[secondTransferIndex];
                    if (secondTransferId == transferId ||
                        firstPattern.stopIds
                            .take(transferIndex + 1)
                            .contains(secondTransferId)) {
                      continue;
                    }
                    final secondDuration = secondPattern.durationMinutes(
                      secondStart,
                      secondTransferIndex,
                      transferTime,
                    );
                    if (secondDuration == null) continue;
                    final secondWait = secondPattern.waitingMinutesAt(
                      transferTime,
                      secondStart,
                    );
                    final secondTransferTime = transferTime.add(
                      Duration(minutes: secondDuration + (secondWait ?? 0)),
                    );
                    for (final thirdPattern
                        in _patternsByStop[secondTransferId] ??
                            const <_RoutePattern>[]) {
                      if (!allowedModes.contains(thirdPattern.route.mode) ||
                          thirdPattern.route.id == firstPattern.route.id ||
                          thirdPattern.route.id == secondPattern.route.id ||
                          !thirdPattern.isActiveOn(secondTransferTime)) {
                        continue;
                      }
                      for (final finalDestination
                          in destinationsByPattern[thirdPattern] ??
                              const <
                                ({
                                  _GtfsStop stop,
                                  int distanceMeters,
                                  int index,
                                })
                              >[]) {
                        if (finalDestination.stop.id == secondTransferId ||
                            finalDestination.stop.id == transferId ||
                            firstPattern.stopIds
                                .take(transferIndex + 1)
                                .contains(finalDestination.stop.id) ||
                            secondPattern.stopIds
                                .take(secondTransferIndex)
                                .contains(finalDestination.stop.id)) {
                          continue;
                        }
                        for (final thirdStart in thirdPattern.indicesOf(
                          secondTransferId,
                        )) {
                          if (!thirdPattern.hasServiceAt(
                            secondTransferTime,
                            thirdStart,
                          )) {
                            continue;
                          }
                          if (finalDestination.index <= thirdStart) continue;
                          addCandidate(
                            startEntry.stop,
                            finalDestination.stop,
                            startEntry.distanceMeters,
                            finalDestination.distanceMeters,
                            [
                              _RideSlice(
                                firstPattern,
                                startIndex,
                                transferIndex,
                              ),
                              _RideSlice(
                                secondPattern,
                                secondStart,
                                secondTransferIndex,
                              ),
                              _RideSlice(
                                thirdPattern,
                                thirdStart,
                                finalDestination.index,
                              ),
                            ],
                          );
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    final routes = <RouteOption>[];
    for (final itinerary in candidatesBySignature.values) {
      final route = _buildRoute(
        itinerary,
        origin: origin,
        destination: destination,
        departureTime: departureTime,
      );
      if (route != null) routes.add(route);
    }
    routes.sort((a, b) {
      final transferOrder = a.transfers.compareTo(b.transfers);
      if (transferOrder != 0) return transferOrder;
      final timeOrder = a.totalMinutes.compareTo(b.totalMinutes);
      if (timeOrder != 0) return timeOrder;
      final aFare = a.fareForPassenger('Regular');
      final bFare = b.fareForPassenger('Regular');
      if (aFare == null || bFare == null) {
        if (aFare != null) return -1;
        if (bFare != null) return 1;
      } else {
        final fareOrder = aFare.compareTo(bFare);
        if (fareOrder != 0) return fareOrder;
      }
      return a.id.compareTo(b.id);
    });
    return List.unmodifiable(routes);
  }

  RouteOption? _buildRoute(
    _Itinerary itinerary, {
    required Place origin,
    required Place destination,
    required DateTime departureTime,
  }) {
    final segments = <Segment>[];
    final walkingMeters =
        itinerary.accessWalkMeters + itinerary.egressWalkMeters;
    var waitingMinutes = 0;
    var rideDepartureTime = departureTime;
    var headwayAvailable = true;
    final routeFares = <String, double>{
      for (final passenger in _passengerTypes) passenger: 0,
    };
    var allFaresAvailable = true;

    if (itinerary.accessWalkMeters > 0) {
      segments.add(
        _walkingSegment(
          origin,
          _place(
            itinerary.originStop,
            itinerary.rides.first.pattern.route.mode,
          ),
          itinerary.accessWalkMeters,
        ),
      );
    }
    for (final ride in itinerary.rides) {
      final pattern = ride.pattern;
      final stopIds = pattern.stopIds.sublist(
        ride.boardingIndex,
        ride.alightingIndex + 1,
      );
      final stops = [for (final id in stopIds) _stops[id]!];
      final distanceKm = pattern.distanceKm(
        ride.boardingIndex,
        ride.alightingIndex,
        _stops,
      );
      final rideMinutes = pattern.durationMinutes(
        ride.boardingIndex,
        ride.alightingIndex,
        rideDepartureTime,
      );
      if (rideMinutes == null) return null;
      final wait = pattern.waitingMinutesAt(
        rideDepartureTime,
        ride.boardingIndex,
      );
      if (wait == null) {
        headwayAvailable = false;
      } else {
        waitingMinutes += wait;
      }
      rideDepartureTime = rideDepartureTime.add(
        Duration(minutes: rideMinutes + (wait ?? 0)),
      );
      final quote = _fareRules.quote(
        mode: pattern.route.mode,
        distanceKm: distanceKm,
        boardingStop: stops.first.name,
        alightingStop: stops.last.name,
        fareClass: pattern.route.fareClass,
      );
      final regularFare = quote?.regular;
      final rideFares = {
        for (final passenger in _passengerTypes)
          passenger: quote?.forPassenger(passenger),
      };
      final rideFareAvailable =
          regularFare != null && rideFares.values.every((fare) => fare != null);
      if (!rideFareAvailable) {
        allFaresAvailable = false;
      } else if (allFaresAvailable) {
        for (final passenger in _passengerTypes) {
          routeFares[passenger] =
              routeFares[passenger]! + rideFares[passenger]!;
        }
      }
      final mode = pattern.route.mode;
      final shortName = pattern.route.shortName;
      final shapeGeometry = pattern.geometryForInterval(stops);
      final routeDescription = shortName.isEmpty
          ? pattern.route.longName
          : '$shortName · ${pattern.route.longName}';
      segments.add(
        Segment(
          transportMode: mode,
          origin: stops.first.name,
          destination: stops.last.name,
          direction: '$mode route $shortName',
          estimatedMinutes: rideMinutes,
          waitMinutes: wait,
          fare: regularFare ?? 0.0,
          fareQuote: quote,
          fareAvailable: rideFareAvailable,
          stops: stops.length - 1,
          originPlace: _place(stops.first, mode),
          destinationPlace: _place(stops.last, mode),
          geometry:
              shapeGeometry ?? [stops.first.location, stops.last.location],
          geometryIsApproximate: shapeGeometry == null,
          intermediateStops: [
            for (final stop in stops.skip(1).take(stops.length - 2))
              _place(stop, mode),
          ],
          routeName: routeDescription,
          startName: stops.first.name,
          endName: stops.last.name,
        ),
      );
    }
    if (itinerary.egressWalkMeters > 0) {
      segments.add(
        _walkingSegment(
          _place(
            itinerary.destinationStop,
            itinerary.rides.last.pattern.route.mode,
          ),
          destination,
          itinerary.egressWalkMeters,
        ),
      );
    }
    if (segments.isEmpty) return null;

    final tripMinutes = totalRouteDurationMinutes(segments);
    final signature = itinerary.rides
        .map(
          (ride) =>
              '${ride.pattern.route.id}:${ride.pattern.stopIds[ride.boardingIndex]}'
              '>${ride.pattern.stopIds[ride.alightingIndex]}',
        )
        .join('|');
    final totalFare = allFaresAvailable ? routeFares['Regular']! : 0.0;
    return RouteOption(
      id: 'gtfs-${_safeId(signature)}',
      label: 'GTFS route',
      title: itinerary.rides
          .map((ride) {
            final route = ride.pattern.route;
            return '${route.mode} ${route.shortName}'.trim();
          })
          .join(' + '),
      legs: List.unmodifiable(segments),
      estimatedMinutes: tripMinutes,
      totalFare: totalFare,
      transfers: itinerary.rides.length - 1,
      walkingDistance: walkingMeters,
      isRecommended: false,
      tags: const {'GTFS'},
      originPlace: origin,
      destinationPlace: destination,
      geometry: _joinGeometry(segments),
      faresByPassengerType: allFaresAvailable
          ? Map.unmodifiable(routeFares)
          : const {},
      departureTime: departureTime,
      waitingMinutes: waitingMinutes,
      headwayEstimateAvailable: headwayAvailable,
      dataSource: dataSource,
    );
  }

  List<({_GtfsStop stop, int distanceMeters})> _nearbyStops(
    LatLng point,
    double maximumDistance,
    Set<String> allowedModes,
  ) {
    final modeKey = (allowedModes.toList()..sort()).join('|');
    final cacheKey = (
      point.latitude,
      point.longitude,
      maximumDistance,
      modeKey,
    );
    final cached = _nearbyStopCache[cacheKey];
    if (cached != null) return cached;

    final candidates = <({_GtfsStop stop, int distanceMeters})>[];
    final latitudeRadius = maximumDistance / 110000;
    final longitudeScale = math.cos(point.latitude * math.pi / 180).abs();
    final longitudeRadius = longitudeScale < 0.1
        ? 360.0
        : maximumDistance / (100000 * longitudeScale);
    for (final stop in _stops.values) {
      if ((stop.location.latitude - point.latitude).abs() > latitudeRadius ||
          (stop.location.longitude - point.longitude).abs() > longitudeRadius) {
        continue;
      }
      final distance = const Distance()
          .as(LengthUnit.Meter, point, stop.location)
          .round();
      if (distance <= maximumDistance) {
        candidates.add((stop: stop, distanceMeters: distance));
      }
    }
    candidates.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    final selectedStops = <String, ({_GtfsStop stop, int distanceMeters})>{
      for (final candidate in candidates.take(5)) candidate.stop.id: candidate,
      for (final candidate in candidates)
        if ((_patternsByStop[candidate.stop.id] ?? const <_RoutePattern>[]).any(
          (pattern) =>
              allowedModes.contains(pattern.route.mode) &&
              (pattern.route.mode.startsWith('LRT-') ||
                  pattern.route.mode.startsWith('MRT-')),
        ))
          candidate.stop.id: candidate,
    };
    final nearestStops = selectedStops.values.toList()
      ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    final immutableStops =
        List<({_GtfsStop stop, int distanceMeters})>.unmodifiable(nearestStops);
    if (_nearbyStopCache.length >= 64) {
      _nearbyStopCache.remove(_nearbyStopCache.keys.first);
    }
    _nearbyStopCache[cacheKey] = immutableStops;
    return immutableStops;
  }

  Segment _walkingSegment(Place from, Place to, int distanceMeters) => Segment(
    transportMode: 'Walk',
    origin: from.name,
    destination: to.name,
    direction: 'Walk to ${to.name}',
    estimatedMinutes: (distanceMeters / 75).ceil(),
    fare: 0,
    walkingDistance: distanceMeters,
    originPlace: from,
    destinationPlace: to,
    geometry: [from.location, to.location],
    geometryIsApproximate: true,
    distanceMeters: distanceMeters,
  );

  Place _place(_GtfsStop stop, String mode) => Place(
    id: 'gtfs-${stop.id}',
    name: stop.name,
    area: 'Manila',
    type: mode.startsWith('LRT-') ? PlaceType.station : PlaceType.stop,
    location: stop.location,
    transportModes: [mode],
  );

  List<LatLng> _joinGeometry(List<Segment> segments) {
    final points = <LatLng>[];
    for (final segment in segments) {
      for (final point in segment.path) {
        if (points.isEmpty || points.last != point) points.add(point);
      }
    }
    return points;
  }

  static const _passengerTypes = ['Regular', 'Student', 'Senior', 'PWD'];

  static Map<String, List<_RoutePattern>> _indexPatterns(
    List<_RoutePattern> patterns,
  ) {
    final indexed = <String, List<_RoutePattern>>{};
    for (final pattern in patterns) {
      for (final stopId in pattern.stopIds.toSet()) {
        indexed.putIfAbsent(stopId, () => []).add(pattern);
      }
    }
    return {
      for (final entry in indexed.entries)
        entry.key: List.unmodifiable(entry.value),
    };
  }

  static String _displayMode(String mode) => switch (mode) {
    'lrt1' => 'LRT-1',
    'lrt2' => 'LRT-2',
    'bus' => 'City bus (PUB)',
    'jeepney' => 'Jeepney',
    _ => throw FormatException('Unsupported GTFS route mode "$mode".'),
  };

  static String? _fareClass(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty) return null;
    if (const {
      'ordinary_pub',
      'aircon_pub',
      'traditional_puj',
      'modern_electric_puj',
    }.contains(normalized)) {
      return normalized;
    }
    throw FormatException('Unsupported GTFS fare class "$normalized".');
  }

  static String _safeId(String value) =>
      value.toLowerCase().replaceAll(RegExp('[^a-z0-9-]+'), '-');
}

LocalGtfsPlanner _parsePlannerAssets(Map<String, String> values) =>
    LocalGtfsPlanner.fromCsvTexts(
      stops: values['stops']!,
      routes: values['routes']!,
      trips: values['trips']!,
      stopTimes: values['stopTimes']!,
      frequencies: values['frequencies']!,
      shapes: values['shapes']!,
      calendar: values['calendar']!,
      agency: values['agency']!,
      feedInfo: values['feedInfo']!,
      routeModes: values['routeModes']!,
      fareConfig: values['fares']!,
    );

class _GtfsStop {
  const _GtfsStop({
    required this.id,
    required this.name,
    required this.location,
  });

  final String id;
  final String name;
  final LatLng location;
}

class _GtfsRoute {
  const _GtfsRoute({
    required this.id,
    required this.shortName,
    required this.longName,
    required this.mode,
    required this.fareClass,
  });

  final String id;
  final String shortName;
  final String longName;
  final String mode;
  final String? fareClass;
}

class _GtfsStopTime {
  const _GtfsStopTime({
    required this.sequence,
    required this.stopId,
    required this.arrivalSeconds,
    required this.departureSeconds,
  });

  final int sequence;
  final String stopId;
  final int arrivalSeconds;
  final int departureSeconds;
}

class _GtfsTripPattern {
  const _GtfsTripPattern({
    required this.tripId,
    required this.times,
    required this.frequencies,
    required this.shapeId,
    required this.serviceId,
  });

  final String tripId;
  final List<_GtfsStopTime> times;
  final List<_GtfsFrequency> frequencies;
  final String? shapeId;
  final String? serviceId;
}

class _GtfsFrequency {
  const _GtfsFrequency({
    required this.startSeconds,
    required this.endSeconds,
    required this.headwaySeconds,
  });

  final int startSeconds;
  final int endSeconds;
  final int headwaySeconds;

  bool includes(int seconds) => seconds >= startSeconds && seconds < endSeconds;
}

class _RoutePattern {
  _RoutePattern({
    required this.route,
    required this.stopIds,
    required this.shapePointsById,
    required this.serviceCalendars,
  }) : _indicesByStop = _indexStopIds(stopIds);

  final _GtfsRoute route;
  final List<String> stopIds;
  final Map<String, List<LatLng>> shapePointsById;
  final Map<String, _ServiceCalendar> serviceCalendars;
  final List<_GtfsTripPattern> trips = [];
  final Map<String, List<int>> _indicesByStop;
  final Map<int, List<_GtfsTripPattern>> _activeTripCache = {};
  final Map<(int, int, int, int), int> _durationCache = {};
  final Map<(int, int), double> _distanceCache = {};
  static const _maximumCachedIntervals = 256;

  List<int> indicesOf(String stopId) => _indicesByStop[stopId] ?? const <int>[];

  List<_GtfsTripPattern> _activeTripsAt(DateTime departureTime) {
    final dateKey =
        departureTime.year * 10000 +
        departureTime.month * 100 +
        departureTime.day;
    return _activeTripCache.putIfAbsent(
      dateKey,
      () => [
        for (final trip in trips)
          if (trip.serviceId == null ||
              serviceCalendars[trip.serviceId]?.matchesEstimateDate(
                    departureTime,
                  ) ==
                  true)
            trip,
      ],
    );
  }

  bool isActiveOn(DateTime departureTime) =>
      _activeTripsAt(departureTime).isNotEmpty;

  bool hasServiceAt(DateTime departureTime, int boardingIndex) {
    return _eligibleTripsAt(departureTime, boardingIndex).isNotEmpty;
  }

  List<_GtfsTripPattern> _eligibleTripsAt(
    DateTime departureTime,
    int boardingIndex,
  ) {
    if (boardingIndex < 0) return const [];
    final serviceSeconds =
        departureTime.hour * 3600 +
        departureTime.minute * 60 +
        departureTime.second;
    final eligibleTrips = <_GtfsTripPattern>[];
    for (final trip in _activeTripsAt(departureTime)) {
      if (boardingIndex >= trip.times.length) continue;
      final frequencies = _frequenciesAt(trip, boardingIndex);
      final isAvailable = frequencies.isEmpty
          ? trip.times[boardingIndex].departureSeconds >= serviceSeconds
          : frequencies.any((frequency) => frequency.includes(serviceSeconds));
      if (isAvailable) eligibleTrips.add(trip);
    }
    return eligibleTrips;
  }

  List<_GtfsFrequency> _frequenciesAt(
    _GtfsTripPattern trip,
    int boardingIndex,
  ) {
    if (trip.frequencies.isEmpty ||
        boardingIndex >= trip.times.length ||
        trip.times.isEmpty) {
      return trip.frequencies;
    }
    final offset =
        trip.times[boardingIndex].departureSeconds -
        trip.times.first.departureSeconds;
    return [
      for (final frequency in trip.frequencies)
        _GtfsFrequency(
          startSeconds: frequency.startSeconds + offset,
          endSeconds: frequency.endSeconds + offset,
          headwaySeconds: frequency.headwaySeconds,
        ),
    ];
  }

  List<LatLng>? geometryForInterval(List<_GtfsStop> rideStops) {
    final referencedShapeIds = trips
        .map((trip) => trip.shapeId)
        .whereType<String>()
        .toSet();
    if (referencedShapeIds.length != 1 || rideStops.length < 2) return null;
    final shape = shapePointsById[referencedShapeIds.single];
    if (shape == null || shape.length < 2) return null;
    for (var index = 1; index < shape.length; index++) {
      if (const Distance().as(
            LengthUnit.Meter,
            shape[index - 1],
            shape[index],
          ) >
          LocalGtfsPlanner._maximumShapeSegmentDistanceMeters) {
        return null;
      }
    }

    final matchedPoints = <({int index, double distance})>[];
    for (final stop in rideStops) {
      var closestIndex = 0;
      var closestDistance = double.infinity;
      for (var index = 0; index < shape.length; index++) {
        final distance = const Distance().as(
          LengthUnit.Meter,
          stop.location,
          shape[index],
        );
        if (distance < closestDistance) {
          closestIndex = index;
          closestDistance = distance;
        }
      }
      if (closestDistance > LocalGtfsPlanner._maximumShapeStopDistanceMeters) {
        return null;
      }
      matchedPoints.add((index: closestIndex, distance: closestDistance));
    }

    final indices = matchedPoints.map((point) => point.index).toList();
    var ascending = true;
    var descending = true;
    for (var index = 1; index < indices.length; index++) {
      if (indices[index] < indices[index - 1]) ascending = false;
      if (indices[index] > indices[index - 1]) descending = false;
    }
    if (!ascending && !descending) return null;

    final first = math.min(indices.first, indices.last);
    final last = math.max(indices.first, indices.last);
    if (first == last) return null;
    final points = shape.sublist(first, last + 1);
    if (descending) return List.unmodifiable(points.reversed);
    return List.unmodifiable(points);
  }

  int? waitingMinutesAt(DateTime departureTime, int boardingIndex) {
    final serviceSeconds =
        departureTime.hour * 3600 +
        departureTime.minute * 60 +
        departureTime.second;
    final eligibleTrips = _eligibleTripsAt(departureTime, boardingIndex);
    final headways = [
      for (final trip in eligibleTrips)
        for (final frequency in _frequenciesAt(trip, boardingIndex))
          if (frequency.includes(serviceSeconds)) frequency.headwaySeconds,
    ];
    final minimumWaitMinutes =
        route.mode == 'LRT-1' || route.mode == 'LRT-2' ? 2 : 5;
    if (headways.isNotEmpty) {
      return math.max(
        minimumWaitMinutes,
        (headways.reduce((total, value) => total + value) /
                headways.length /
                120)
            .ceil(),
      );
    }
    final departures = [
      for (final trip in eligibleTrips)
        if (boardingIndex < trip.times.length &&
            trip.times[boardingIndex].departureSeconds >= serviceSeconds)
          trip.times[boardingIndex].departureSeconds,
    ];
    if (departures.isEmpty) return null;
    final nextDeparture = departures.reduce(
      (earlier, later) => earlier < later ? earlier : later,
    );
    return math.max(
      minimumWaitMinutes,
      ((nextDeparture - serviceSeconds) / 60).ceil(),
    );
  }

  int? durationMinutes(int startIndex, int endIndex, DateTime departureTime) {
    final dateKey =
        departureTime.year * 10000 +
        departureTime.month * 100 +
        departureTime.day;
    final serviceSeconds =
        departureTime.hour * 3600 +
        departureTime.minute * 60 +
        departureTime.second;
    final key = (startIndex, endIndex, dateKey, serviceSeconds);
    final cached = _durationCache[key];
    if (cached != null) return cached;
    final durations = <int>[];
    for (final trip in _eligibleTripsAt(departureTime, startIndex)) {
      if (endIndex >= trip.times.length) continue;
      final seconds =
          trip.times[endIndex].arrivalSeconds -
          trip.times[startIndex].departureSeconds;
      if (seconds > 0) durations.add(seconds);
    }
    if (durations.isEmpty) return null;
    durations.sort();
    final median = durations[durations.length ~/ 2];
    final result = math.max(1, (median / 60).round());
    if (_durationCache.length < _maximumCachedIntervals) {
      _durationCache[key] = result;
    }
    return result;
  }

  double distanceKm(
    int startIndex,
    int endIndex,
    Map<String, _GtfsStop> stops,
  ) {
    final key = (startIndex, endIndex);
    final cached = _distanceCache[key];
    if (cached != null) return cached;
    var meters = 0.0;
    for (var index = startIndex + 1; index <= endIndex; index++) {
      meters += const Distance().as(
        LengthUnit.Meter,
        stops[stopIds[index - 1]]!.location,
        stops[stopIds[index]]!.location,
      );
    }
    final distanceKm = meters / 1000;
    if (_distanceCache.length < _maximumCachedIntervals) {
      _distanceCache[key] = distanceKm;
    }
    return distanceKm;
  }

  static Map<String, List<int>> _indexStopIds(List<String> stopIds) {
    final indices = <String, List<int>>{};
    for (var index = 0; index < stopIds.length; index++) {
      indices.putIfAbsent(stopIds[index], () => []).add(index);
    }
    return {
      for (final entry in indices.entries)
        entry.key: List<int>.unmodifiable(entry.value),
    };
  }
}

class _ServiceCalendar {
  const _ServiceCalendar({
    required this.weekdays,
    required this.startDate,
    required this.endDate,
  });

  final List<bool> weekdays;
  final DateTime startDate;
  final DateTime endDate;

  bool matchesEstimateDate(DateTime date) =>
      !date.isBefore(startDate) &&
      !date.isAfter(endDate) &&
      weekdays[date.weekday - 1];

  factory _ServiceCalendar.fromRow(Map<String, String> row) {
    final weekdays = [
      for (final day in const [
        'monday',
        'tuesday',
        'wednesday',
        'thursday',
        'friday',
        'saturday',
        'sunday',
      ])
        switch (_required(row, day, 'calendar.txt')) {
          '0' => false,
          '1' => true,
          _ => throw FormatException('calendar.txt has an invalid $day flag.'),
        },
    ];
    final startDate = _calendarDate(
      _required(row, 'start_date', 'calendar.txt'),
    );
    final endDate = _calendarDate(_required(row, 'end_date', 'calendar.txt'));
    if (endDate.isBefore(startDate)) {
      throw const FormatException('calendar.txt has an invalid date range.');
    }
    return _ServiceCalendar(
      weekdays: List.unmodifiable(weekdays),
      startDate: startDate,
      endDate: endDate,
    );
  }
}

DateTime _calendarDate(String value) {
  if (!RegExp(r'^\d{8}$').hasMatch(value)) {
    throw const FormatException('calendar.txt has an invalid date.');
  }
  final year = int.parse(value.substring(0, 4));
  final month = int.parse(value.substring(4, 6));
  final day = int.parse(value.substring(6, 8));
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    throw const FormatException('calendar.txt has an invalid date.');
  }
  return date;
}

class _RideSlice {
  const _RideSlice(this.pattern, this.boardingIndex, this.alightingIndex);

  final _RoutePattern pattern;
  final int boardingIndex;
  final int alightingIndex;
}

class _Itinerary {
  const _Itinerary({
    required this.originStop,
    required this.destinationStop,
    required this.accessWalkMeters,
    required this.egressWalkMeters,
    required this.rides,
  });

  final _GtfsStop originStop;
  final _GtfsStop destinationStop;
  final int accessWalkMeters;
  final int egressWalkMeters;
  final List<_RideSlice> rides;
}

List<Map<String, String>> _csvRecords(
  String contents,
  String filename, {
  bool allowMissingTrailingFields = false,
}) {
  final rows = _parseCsv(contents);
  if (rows.isEmpty) throw FormatException('$filename is empty.');
  final headers = rows.first;
  if (headers.toSet().length != headers.length) {
    throw FormatException('$filename has duplicate headers.');
  }
  return [
    for (final row in rows.skip(1))
      if (row.any((value) => value.isNotEmpty))
        if (row.length == headers.length)
          Map.fromIterables(headers, row)
        else if (allowMissingTrailingFields && row.length < headers.length)
          Map.fromIterables(headers, [
            ...row,
            ...List.filled(headers.length - row.length, ''),
          ])
        else
          throw FormatException('$filename has a row with an invalid width.'),
  ];
}

List<List<String>> _parseCsv(String contents) {
  final source = contents.startsWith('\uFEFF')
      ? contents.substring(1)
      : contents;
  final rows = <List<String>>[];
  var row = <String>[];
  var field = StringBuffer();
  var quoted = false;
  for (var index = 0; index < source.length; index++) {
    final character = source[index];
    if (quoted) {
      if (character == '"' &&
          index + 1 < source.length &&
          source[index + 1] == '"') {
        field.write('"');
        index++;
      } else if (character == '"') {
        quoted = false;
      } else {
        field.write(character);
      }
    } else if (character == '"' && field.isEmpty) {
      quoted = true;
    } else if (character == ',') {
      row.add(field.toString());
      field = StringBuffer();
    } else if (character == '\n' || character == '\r') {
      if (character == '\r' &&
          index + 1 < source.length &&
          source[index + 1] == '\n') {
        index++;
      }
      row.add(field.toString());
      rows.add(row);
      row = [];
      field = StringBuffer();
    } else {
      field.write(character);
    }
  }
  if (quoted) throw const FormatException('CSV contains an unclosed quote.');
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    rows.add(row);
  }
  return rows;
}

String _required(Map<String, String> row, String field, String filename) {
  final value = row[field]?.trim();
  if (value == null || value.isEmpty) {
    throw FormatException('$filename has a missing $field value.');
  }
  return value;
}

double _decimal(Map<String, String> row, String field, String filename) {
  final value = double.tryParse(_required(row, field, filename));
  if (value == null || !value.isFinite) {
    throw FormatException('$filename has an invalid $field value.');
  }
  return value;
}

int _integer(Map<String, String> row, String field, String filename) {
  final value = int.tryParse(_required(row, field, filename));
  if (value == null) throw FormatException('$filename has an invalid $field.');
  return value;
}

int _serviceSeconds(String value) {
  final match = RegExp(r'^(\d+):([0-5]\d):([0-5]\d)$').firstMatch(value);
  if (match == null) {
    throw FormatException('Invalid GTFS service time "$value".');
  }
  return int.parse(match.group(1)!) * 3600 +
      int.parse(match.group(2)!) * 60 +
      int.parse(match.group(3)!);
}
