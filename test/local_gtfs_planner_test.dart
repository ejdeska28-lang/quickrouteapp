import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/mock_routes.dart' show RouteStepKind, Segment;
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/data/transit_fare_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('exposes only the feed records named as LRT stations', () async {
    final planner = await LocalGtfsPlanner.loadFromAssets();
    final stations = planner.railStations;

    expect(stations, hasLength(16));
    expect(
      stations.map((station) => station.name),
      containsAll(['Vito Cruz', 'Recto', 'Legarda', 'V. Mapa']),
    );
    expect(
      stations.every((station) => station.type == PlaceType.station),
      isTrue,
    );
  });

  test('plans direct and one-transfer rides from ordered GTFS stops', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,North Terminal,14.56,120.98
B,"Mid, Market",14.57,120.98
C,South Terminal,14.58,120.98
''',
      routes: '''
route_id,route_short_name,route_long_name
J1,J1,"Jeepney, north loop"
B1,B1,City bus south
''',
      trips: '''
trip_id,route_id
J1_1,J1
J1_2,J1
B1_1,B1
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
J1_1,1,A,00:00:00,00:00:00
J1_1,2,B,00:10:00,00:10:00
J1_1,3,C,00:20:00,00:20:00
J1_2,1,A,00:00:00,00:00:00
J1_2,2,B,00:15:00,00:15:00
J1_2,3,C,00:30:00,00:30:00
B1_1,1,B,00:00:00,00:00:00
B1_1,2,C,00:12:00,00:12:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
J1_1,05:00:00,07:00:00,600,0
J1_2,07:00:00,09:00:00,900,0
B1_1,05:00:00,09:00:00,480,0
''',
      routeModes: '''
route_id,mode,fare_class
J1,jeepney,traditional_puj
B1,bus,
''',
      fareConfig: _fareConfig,
    );
    final leaveTime = DateTime(2026, 6, 1, 8);
    final origin = _place('origin', 'Origin', 14.56, 120.98);
    final destination = _place('destination', 'Destination', 14.58, 120.98);

    final direct = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: leaveTime,
      allowedModes: const {'Jeepney'},
    );
    expect(direct, hasLength(1));
    final directRoute = direct.single;
    final directRide = directRoute.legs.single;
    expect(directRide.path, [
      const LatLng(14.56, 120.98),
      const LatLng(14.58, 120.98),
    ]);
    expect(directRide.geometryIsApproximate, isTrue);
    expect(directRide.intermediateStops.single.name, 'Mid, Market');
    expect(directRide.routeName, 'J1 · Jeepney, north loop');
    expect(directRoute.departureTime, leaveTime);
    expect(directRoute.waitingMinutes, 8);
    expect(directRoute.headwayEstimateAvailable, isTrue);
    expect(directRoute.estimatedMinutes, 38);
    expect(directRoute.durationBreakdownMinutes, directRoute.totalMinutes);
    expect(directRoute.initialWaitingMinutes, 8);
    expect(directRide.waitMinutes, 8);
    expect(directRide.fareAvailable, isFalse);
    expect(directRoute.fareForPassenger('Regular'), isNull);
    expect(directRoute.fareForPassenger('Student'), isNull);

    final transfer = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: leaveTime,
      allowedModes: const {'Jeepney', 'City bus (PUB)'},
    );
    expect(
      transfer.any(
        (route) =>
            route.transfers == 1 &&
            route.legs
                    .where((leg) => leg.transportMode != 'Walk')
                    .map((leg) => leg.transportMode)
                    .toSet()
                    .length ==
                2,
      ),
      isTrue,
    );
    final transferRoute = transfer.firstWhere((route) => route.transfers == 1);
    expect(transferRoute.fareForPassenger('Regular'), isNull);
    expect(
      transferRoute.legs.where((leg) => leg.transportMode != 'Walk'),
      isNotEmpty,
    );
    final transferStep = transferRoute.steps.singleWhere(
      (step) => step.title.startsWith('Transfer at '),
    );
    expect(transferStep.durationMinutes, 0);
    expect(transferStep.instructions, contains('not estimated'));
    expect(transferRoute.durationBreakdownMinutes, transferRoute.totalMinutes);
    expect(
      transferRoute.transferWaitingMinutes,
      transferRoute.waitingMinutes - transferRoute.initialWaitingMinutes,
    );
  });

  test('applies minimum headway waits by transit mode', () {
    const scenarios = <({
      String mode,
      String allowedMode,
      int expectedWaitMinutes,
    })>[
      (mode: 'jeepney', allowedMode: 'Jeepney', expectedWaitMinutes: 5),
      (mode: 'lrt1', allowedMode: 'LRT-1', expectedWaitMinutes: 2),
    ];

    for (final scenario in scenarios) {
      final planner = LocalGtfsPlanner.fromCsvTexts(
        stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
B,Destination,14.60,121.00
''',
        routes: '''
route_id,route_short_name,route_long_name
R1,R1,Timed route
''',
        trips: '''
trip_id,route_id
T1,R1
''',
        stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
''',
        frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,08:00:00,60,0
''',
        routeModes: 'route_id,mode\nR1,${scenario.mode}\n',
        fareConfig: _fareConfig,
      );

      final routes = planner.plan(
        origin: _place('origin', 'Origin', 14.58, 120.98),
        destination: _place('destination', 'Destination', 14.60, 121.00),
        maximumWalkingDistance: 0,
        departureTime: DateTime(2026, 6, 1, 7),
        allowedModes: {scenario.allowedMode},
      );

      expect(routes, hasLength(1));
      expect(routes.single.waitingMinutes, scenario.expectedWaitMinutes);
    }
  });

  test('plans two transfers when required by ordered GTFS stop sequences', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.56,120.98
X,First transfer,14.57,120.98
Y,Second transfer,14.58,120.98
B,Destination,14.59,120.98
''',
      routes: '''
route_id,route_short_name,route_long_name
J1,J1,Origin to first transfer
B1,B1,First to second transfer
J2,J2,Second transfer to destination
''',
      trips: '''
trip_id,route_id
J1_1,J1
B1_1,B1
J2_1,J2
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
J1_1,1,A,07:00:00,07:00:00
J1_1,2,X,07:10:00,07:10:00
B1_1,1,X,07:00:00,07:00:00
B1_1,2,Y,07:20:00,07:20:00
J2_1,1,Y,07:00:00,07:00:00
J2_1,2,B,07:10:00,07:10:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
J1_1,05:00:00,09:00:00,600,0
B1_1,05:00:00,09:00:00,600,0
J2_1,05:00:00,09:00:00,600,0
''',
      routeModes: '''
route_id,mode,fare_class
J1,jeepney,
B1,bus,
J2,jeepney,
''',
      fareConfig: _fareConfig,
    );

    final routes = planner.plan(
      origin: _place('origin', 'Origin', 14.56, 120.98),
      destination: _place('destination', 'Destination', 14.59, 120.98),
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 6, 1, 7),
      allowedModes: const {'Jeepney', 'City bus (PUB)'},
    );

    expect(routes, hasLength(1));
    final route = routes.single;
    expect(route.transfers, 2);
    expect(
      route.legs
          .where((leg) => leg.transportMode != 'Walk')
          .map((leg) => leg.routeName.split(' · ').first),
      ['J1', 'B1', 'J2'],
    );
    expect(
      route.steps.where((step) => step.kind == RouteStepKind.transfer),
      hasLength(2),
    );
    expect(route.fareForPassenger('Regular'), isNull);
  });

  test('uses only aligned GTFS shapes and falls back to stop markers', () {
    LocalGtfsPlanner createPlanner(String shapeRows) =>
        LocalGtfsPlanner.fromCsvTexts(
          stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
B,Middle,14.5900,120.9900
C,Destination,14.6000,121.0000
''',
          routes: '''
route_id,route_short_name,route_long_name
R1,R1,Shaped route
''',
          trips: '''
trip_id,route_id,shape_id
T1,R1,S1
''',
          stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:10:00,07:10:00
T1,3,C,07:20:00,07:20:00
''',
          frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
''',
          shapes: shapeRows,
          routeModes: 'route_id,mode\nR1,jeepney\n',
          fareConfig: _fareConfig,
        );
    List<Segment> plan(LocalGtfsPlanner planner) => planner
        .plan(
          origin: _place('origin', 'Origin', 14.58, 120.98),
          destination: _place('destination', 'Destination', 14.60, 121.00),
          maximumWalkingDistance: 0,
          departureTime: DateTime(2026, 6, 1, 7),
          allowedModes: const {'Jeepney'},
        )
        .single
        .legs;

    final validRide = plan(
      createPlanner('''
shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,120.9900
S1,3,14.6000,121.0000
'''),
    ).single;
    expect(validRide.geometryIsApproximate, isFalse);
    expect(validRide.path, [
      const LatLng(14.58, 120.98),
      const LatLng(14.59, 120.99),
      const LatLng(14.6, 121),
    ]);

    final invalidCoordinatesRide = plan(
      createPlanner('''
shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,181.0000
S1,3,14.6000,121.0000
'''),
    ).single;
    expect(invalidCoordinatesRide.geometryIsApproximate, isTrue);
    expect(invalidCoordinatesRide.path, [
      const LatLng(14.58, 120.98),
      const LatLng(14.6, 121),
    ]);

    final outOfOrderRide = plan(
      createPlanner('''
shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.6000,121.0000
S1,3,14.5900,120.9900
'''),
    ).single;
    expect(outOfOrderRide.geometryIsApproximate, isTrue);
    expect(outOfOrderRide.path, [
      const LatLng(14.58, 120.98),
      const LatLng(14.6, 121),
    ]);

    final disconnectedShapeRide = plan(
      createPlanner('''
shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5800,121.1000
S1,3,14.5900,120.9900
S1,4,14.6000,121.0000
'''),
    ).single;
    expect(disconnectedShapeRide.geometryIsApproximate, isTrue);
    expect(disconnectedShapeRide.path, [
      const LatLng(14.58, 120.98),
      const LatLng(14.6, 121),
    ]);
  });

  test('rejects trips with duplicate stop sequences', () {
    expect(
      () => LocalGtfsPlanner.fromCsvTexts(
        stops: 'stop_id,stop_name,stop_lat,stop_lon\nA,A,14.58,120.98\n',
        routes: 'route_id,route_short_name,route_long_name\nR1,R1,Route\n',
        trips: 'trip_id,route_id\nT1,R1\n',
        stopTimes: '''trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,1,A,07:10:00,07:10:00
''',
        frequencies: 'trip_id,start_time,end_time,headway_secs,exact_times\n',
        routeModes: 'route_id,mode\nR1,jeepney\n',
        fareConfig: _fareConfig,
      ),
      throwsFormatException,
    );
  });

  test(
    'does not choose one of conflicting trip shapes for a shared pattern',
    () {
      final planner = LocalGtfsPlanner.fromCsvTexts(
        stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
B,Middle,14.5900,120.9900
C,Destination,14.6000,121.0000
''',
        routes: 'route_id,route_short_name,route_long_name\nR1,R1,Route\n',
        trips: '''
trip_id,route_id,shape_id
T1,R1,S1
T2,R1,S2
''',
        stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:10:00,07:10:00
T1,3,C,07:20:00,07:20:00
T2,1,A,07:00:00,07:00:00
T2,2,B,07:10:00,07:10:00
T2,3,C,07:20:00,07:20:00
''',
        frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
T2,00:00:00,24:00:00,600,0
''',
        shapes: '''
shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,120.9900
S1,3,14.6000,121.0000
S2,1,14.5800,120.9800
S2,2,14.5902,120.9902
S2,3,14.6000,121.0000
''',
        routeModes: 'route_id,mode\nR1,jeepney\n',
        fareConfig: _fareConfig,
      );

      final ride = planner
          .plan(
            origin: _place('origin', 'Origin', 14.58, 120.98),
            destination: _place('destination', 'Destination', 14.60, 121.00),
            maximumWalkingDistance: 0,
            departureTime: DateTime(2026, 6, 1, 7),
            allowedModes: const {'Jeepney'},
          )
          .single
          .legs
          .single;

      expect(ride.geometryIsApproximate, isTrue);
      expect(ride.path, [const LatLng(14.58, 120.98), const LatLng(14.6, 121)]);
    },
  );

  test(
    'does not transfer between different stop IDs at nearby coordinates',
    () {
      final planner = LocalGtfsPlanner.fromCsvTexts(
        stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
X1,First stop,14.5900,120.9900
X2,Nearby different stop,14.5900,120.9900
B,Destination,14.6000,121.0000
''',
        routes: '''
route_id,route_short_name,route_long_name
R1,R1,First route
R2,R2,Second route
''',
        trips: '''
trip_id,route_id
T1,R1
T2,R2
''',
        stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,X1,07:10:00,07:10:00
T2,1,X2,07:15:00,07:15:00
T2,2,B,07:25:00,07:25:00
''',
        frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
T2,00:00:00,24:00:00,600,0
''',
        routeModes: '''
route_id,mode
R1,jeepney
R2,bus
''',
        fareConfig: _fareConfig,
      );

      expect(
        planner.plan(
          origin: _place('origin', 'Origin', 14.58, 120.98),
          destination: _place('destination', 'Destination', 14.60, 121.00),
          maximumWalkingDistance: 0,
          departureTime: DateTime(2026, 6, 1, 7),
          allowedModes: const {'Jeepney', 'City bus (PUB)'},
        ),
        isEmpty,
      );
    },
  );

  test('filters by GTFS calendar and estimates frequency wait time', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
B,Destination,14.60,121.00
''',
      routes: '''
route_id,route_short_name,route_long_name
R1,R1,Timed route
''',
      trips: '''
route_id,service_id,trip_id
R1,WK,T1
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,08:00:00,600,0
''',
      calendar: '''
service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,0,0,20200101,20351231
''',
      routeModes: '''
route_id,mode
R1,jeepney
''',
      fareConfig: _fareConfig,
    );
    final origin = _place('origin', 'Origin', 14.58, 120.98);
    final destination = _place('destination', 'Destination', 14.60, 121.00);

    final weekday = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 2, 2, 7),
      allowedModes: const {'Jeepney'},
    );
    final sunday = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 2, 1, 7),
      allowedModes: const {'Jeepney'},
    );
    final outsideFrequencyWindow = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 2, 2, 8),
      allowedModes: const {'Jeepney'},
    );

    expect(weekday.single.totalMinutes, 25);
    expect(weekday.single.waitingMinutes, 5);
    expect(sunday, isEmpty);
    expect(outsideFrequencyWindow, isEmpty);
  });

  test('shifts frequency windows for a downstream boarding stop', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,First stop,14.58,120.98
B,Middle stop,14.59,120.98
C,Last stop,14.60,120.98
''',
      routes: '''
route_id,route_short_name,route_long_name
R1,R1,Timed route
''',
      trips: '''
route_id,service_id,trip_id
R1,WK,T1
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
T1,3,C,07:40:00,07:40:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,08:00:00,600,0
''',
      calendar: '''
service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,1,1,20200101,20351231
''',
      routeModes: '''
route_id,mode
R1,jeepney
''',
      fareConfig: _fareConfig,
    );

    final routes = planner.plan(
      origin: _place('middle', 'Middle', 14.59, 120.98),
      destination: _place('last', 'Last', 14.60, 120.98),
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 2, 2, 8, 10),
      allowedModes: const {'Jeepney'},
    );

    expect(routes, hasLength(1));
    expect(routes.single.waitingMinutes, 5);
    expect(
      routes.single.legs
          .where((leg) => leg.transportMode != 'Walk')
          .single
          .estimatedMinutes,
      20,
    );
  });

  test('uses requested windows for the shared planner parity fixture', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: _parityFixture('stops.txt'),
      routes: _parityFixture('routes.txt'),
      trips: _parityFixture('trips.txt'),
      stopTimes: _parityFixture('stop_times.txt'),
      frequencies: _parityFixture('frequencies.txt'),
      calendar: _parityFixture('calendar.txt'),
      routeModes: _parityFixture('route_modes.csv'),
      fareConfig: _fareConfig,
    );
    final origin = _place('origin', 'Origin', 14.58, 120.98);
    final destination = _place('destination', 'Destination', 14.60, 121.00);

    final frequencyRoutes = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 6, 1, 7, 30),
      allowedModes: const {'Jeepney', 'City bus (PUB)'},
    );
    final directFrequencyRoute = frequencyRoutes.singleWhere(
      (route) => route.transfers == 0,
    );
    final transferFrequencyRoute = frequencyRoutes.singleWhere(
      (route) => route.transfers == 1,
    );

    expect(directFrequencyRoute.initialWaitingMinutes, 7);
    expect(directFrequencyRoute.ridingMinutes, 22);
    expect(directFrequencyRoute.totalMinutes, 29);
    expect(transferFrequencyRoute.initialWaitingMinutes, 5);
    expect(transferFrequencyRoute.transferWaitingMinutes, 5);
    expect(transferFrequencyRoute.ridingMinutes, 21);
    expect(transferFrequencyRoute.totalMinutes, 31);

    final scheduledRoute = planner
        .plan(
          origin: origin,
          destination: destination,
          maximumWalkingDistance: 0,
          departureTime: DateTime(2026, 6, 1, 8, 15),
          allowedModes: const {'Jeepney'},
        )
        .single;
    expect(scheduledRoute.initialWaitingMinutes, 15);
    expect(scheduledRoute.ridingMinutes, 22);
    expect(scheduledRoute.totalMinutes, 37);

    final boundaryRoute = planner
        .plan(
          origin: origin,
          destination: destination,
          maximumWalkingDistance: 0,
          departureTime: DateTime(2026, 6, 1, 8),
          allowedModes: const {'Jeepney'},
        )
        .single;
    expect(boundaryRoute.initialWaitingMinutes, 30);
    expect(boundaryRoute.ridingMinutes, 22);
    expect(boundaryRoute.totalMinutes, 52);

    expect(
      planner.plan(
        origin: origin,
        destination: destination,
        maximumWalkingDistance: 0,
        departureTime: DateTime(2026, 6, 7, 7, 30),
        allowedModes: const {'Jeepney', 'City bus (PUB)'},
      ),
      isEmpty,
    );
    expect(
      planner.plan(
        origin: origin,
        destination: destination,
        maximumWalkingDistance: 0,
        departureTime: DateTime(2026, 6, 1, 8, 31),
        allowedModes: const {'Jeepney', 'City bus (PUB)'},
      ),
      isEmpty,
    );
    for (final outsideDate in [
      DateTime(2019, 12, 31, 7, 30),
      DateTime(2036, 1, 1, 7, 30),
    ]) {
      expect(
        planner.plan(
          origin: origin,
          destination: destination,
          maximumWalkingDistance: 0,
          departureTime: outsideDate,
          allowedModes: const {'Jeepney', 'City bus (PUB)'},
        ),
        isEmpty,
      );
    }
  });

  test('does not estimate service when its calendar is missing', () {
    final planner = LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
B,Destination,14.60,121.00
''',
      routes: '''
route_id,route_short_name,route_long_name
R1,R1,Test route
''',
      trips: '''
trip_id,route_id,service_id
T1,R1,WK
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,09:00:00,600,0
''',
      routeModes: '''
route_id,mode
R1,jeepney
''',
      fareConfig: _fareConfig,
    );

    expect(
      planner.plan(
        origin: _place('origin', 'Origin', 14.58, 120.98),
        destination: _place('destination', 'Destination', 14.60, 121.00),
        maximumWalkingDistance: 0,
        departureTime: DateTime(2026, 6, 1, 7, 30),
        allowedModes: const {'Jeepney'},
      ),
      isEmpty,
    );
  });

  test('rejects unsupported MRT and UV Express route modes', () {
    for (final unsupportedMode in ['mrt3', 'uv_express']) {
      expect(
        () => LocalGtfsPlanner.fromCsvTexts(
          stops: 'stop_id,stop_name,stop_lat,stop_lon\n',
          routes: 'route_id,route_short_name,route_long_name\n',
          trips: 'trip_id,route_id\n',
          stopTimes:
              'trip_id,stop_sequence,stop_id,arrival_time,departure_time\n',
          frequencies: 'trip_id,start_time,end_time,headway_secs,exact_times\n',
          routeModes: 'route_id,mode\nR1,$unsupportedMode\n',
          fareConfig: _fareConfig,
        ),
        throwsFormatException,
      );
    }
  });

  test('bundled Manila GTFS supports a station-matrix LRT-1 fare', () async {
    final planner = await LocalGtfsPlanner.loadFromAssets();
    final routes = planner.plan(
      origin: _place('vito-cruz', 'Vito Cruz', 14.5636, 120.995),
      destination: _place('pedro-gil', 'Pedro Gil', 14.5763, 120.988),
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 6, 1, 8),
      allowedModes: const {'LRT-1'},
    );

    expect(routes, isNotEmpty);
    final route = routes.first;
    final ride = route.legs.single;
    expect(route.dataSource, LocalGtfsPlanner.dataSource);
    expect(ride.transportMode, 'LRT-1');
    expect(ride.path.length, greaterThan(2));
    expect(ride.fareQuote?.source, isNotEmpty);
    expect(ride.fareQuote?.effectiveDate, '2025-04-02');
    expect(ride.fareQuote?.note, contains('physical ID is required'));
    expect(ride.fareQuote?.note, contains('₱16 same-station/Beep-loading'));
    expect(route.fareForPassenger('Regular'), route.totalFare);
    expect(route.fareForPassenger('Student'), isNotNull);
    expect(route.departureTime, DateTime(2026, 6, 1, 8));
  });

  test('bundled GTFS considers Abad Santos to EAC at 8 PM', () async {
    final planner = await LocalGtfsPlanner.loadFromAssets();
    final routes = planner.plan(
      origin: _place('abad-santos', 'Abad Santos LRT', 14.6306, 120.982),
      destination: _place('eac', 'EAC Manila', 14.5824, 120.9863),
      maximumWalkingDistance: 600,
      departureTime: DateTime(2026, 12, 29, 20),
      allowedModes: const {'LRT-1', 'LRT-2', 'Jeepney', 'City bus (PUB)'},
    );

    expect(
      routes.any(
        (route) =>
            route.legs.any((leg) => leg.transportMode == 'LRT-1') &&
            route.legs.any(
              (leg) =>
                  leg.originPlace?.name == 'Abad Santos LRT' &&
                  leg.destinationPlace?.name == 'UN Ave LRT',
            ),
      ),
      isTrue,
    );
    final railRide = routes
        .expand((route) => route.legs)
        .firstWhere((leg) => leg.transportMode == 'LRT-1');
    expect(railRide.geometryIsApproximate, isFalse);
    expect(
      routes
          .expand((route) => route.legs)
          .where((leg) => leg.transportMode == 'Walk')
          .every((leg) => leg.geometryIsApproximate),
      isTrue,
    );
  });

  test('bundled LRT-2 respects its evening frequency window', () async {
    final planner = await LocalGtfsPlanner.loadFromAssets();
    final origin = _place('recto', 'Recto LRT', 14.6035078518, 120.9834301472);
    final destination = _place(
      'legarda',
      'Legarda LRT',
      14.600777309,
      120.9924852848,
    );

    final evening = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 12, 29, 20),
      allowedModes: const {'LRT-2'},
    );
    final afterService = planner.plan(
      origin: origin,
      destination: destination,
      maximumWalkingDistance: 0,
      departureTime: DateTime(2026, 12, 29, 23),
      allowedModes: const {'LRT-2'},
    );

    expect(
      evening.any((route) => route.legs.first.transportMode == 'LRT-2'),
      isTrue,
    );
    expect(afterService, isEmpty);
  });

  test(
    'mode-specific fare formulas and active LRT-2 discount are applied',
    () async {
      final rules = TransitFareRules.fromJson(
        await rootBundle.loadString('docs/data/reference/fare_config.json'),
      );
      final jeepney = rules.quote(
        mode: 'Jeepney',
        fareClass: 'traditional_puj',
        distanceKm: 5,
        boardingStop: '',
        alightingStop: '',
      );
      final bus = rules.quote(
        mode: 'City bus (PUB)',
        fareClass: 'ordinary_pub',
        distanceKm: 6,
        boardingStop: '',
        alightingStop: '',
      );
      final lrt1 = rules.quote(
        mode: 'LRT-1',
        distanceKm: 0,
        boardingStop: 'Vito Cruz LRT',
        alightingStop: 'Pedro Gil LRT',
      );
      final lrt2 = rules.quote(
        mode: 'LRT-2',
        distanceKm: 0,
        boardingStop: 'Recto LRT',
        alightingStop: 'Legarda LRT',
      );

      expect(jeepney?.regular, 16);
      expect(jeepney?.student, 12.75);
      expect(jeepney?.senior, 12.75);
      expect(jeepney?.pwd, 12.75);
      expect(bus?.regular, 17.5);
      expect(bus?.student, 14);
      expect(lrt1?.regular, greaterThan(lrt1!.student!));
      expect(lrt2?.regular, lrt2?.student);
      expect(lrt2?.effectiveDate, '2026-03-23');
    },
  );

  test('shared Python and Dart fare cases have identical results', () async {
    final rules = TransitFareRules.fromJson(
      await rootBundle.loadString('docs/data/reference/fare_config.json'),
    );
    final cases =
        (jsonDecode(
              File('test/fixtures/fare_matrix/cases.json').readAsStringSync(),
            ) as Map<String, dynamic>)['cases']
            as List<dynamic>;
    for (final rawCase in cases) {
      final testCase = rawCase as Map<String, dynamic>;
      final expected = testCase['fares'];
      final fareClass = testCase['fare_class'] as String;
      final quote = rules.quote(
        mode: fareClass.endsWith('_pub') ? 'City bus (PUB)' : 'Jeepney',
        fareClass: fareClass,
        distanceKm: (testCase['distance_km'] as num).toDouble(),
        boardingStop: '',
        alightingStop: '',
      );
      if (testCase['reference_only'] == true) {
        expect(quote, isNull, reason: '$testCase');
        continue;
      }
      if (expected == null) {
        expect(quote, isNull, reason: '$testCase');
        continue;
      }
      final expectedFares = (expected as Map<String, dynamic>).map(
        (key, value) => MapEntry(key, (value as num).toDouble()),
      );
      expect(
        {
          'regular': quote?.regular,
          'student': quote?.student,
          'senior': quote?.senior,
          'pwd': quote?.pwd,
        },
        expectedFares,
        reason: '$testCase',
      );
    }
  });
}

Place _place(String id, String name, double latitude, double longitude) =>
    Place(
      id: id,
      name: name,
      area: 'Manila',
      type: PlaceType.station,
      location: LatLng(latitude, longitude),
      transportModes: const [],
    );

String _parityFixture(String filename) =>
    File('test/fixtures/transit_parity/$filename').readAsStringSync();

const _fareConfig = '''
{
  "modes": {
    "lrt1": {"verified": false}
  },
  "fare_categories": {
    "traditional_puj": {
      "calculation": "base_plus_succeeding_km",
      "base_fare": 14,
      "base_distance_km": 4,
      "succeeding_km_rate": 2,
      "discounted_base_fare": 11.2,
      "discounted_succeeding_km_rate": 1.6,
      "rounding_increment": 0.25,
      "maximum_table_distance_km": 50,
      "source_document": "fixture",
      "effective_date": "2026-09-28"
    },
    "ordinary_pub": {
      "calculation": "base_plus_succeeding_km",
      "base_fare": 15,
      "base_distance_km": 5,
      "succeeding_km_rate": 2.49,
      "discounted_base_fare": 12,
      "discounted_succeeding_km_rate": 1.99,
      "rounding_increment": 0.25,
      "maximum_table_distance_km": 60,
      "source_document": "fixture",
      "effective_date": "2026-09-28"
    }
  }
}
''';
