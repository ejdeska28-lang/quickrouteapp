import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/data/transit_fare_rules.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
route_id,mode
J1,jeepney
B1,bus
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
      const LatLng(14.57, 120.98),
      const LatLng(14.58, 120.98),
    ]);
    expect(directRide.geometryIsApproximate, isTrue);
    expect(directRide.intermediateStops.single.name, 'Mid, Market');
    expect(directRide.routeName, 'J1 · Jeepney, north loop');
    expect(directRoute.departureTime, leaveTime);
    expect(directRoute.waitingMinutes, 8);
    expect(directRoute.headwayEstimateAvailable, isTrue);
    expect(directRoute.estimatedMinutes, 38);
    expect(directRoute.fareForPassenger('Regular'), 14);
    expect(directRoute.fareForPassenger('Student'), 11.25);
    expect(directRoute.totalFare, directRoute.fareForPassenger('Regular'));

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
    final transferStep = transferRoute.steps.singleWhere(
      (step) => step.title.startsWith('Transfer at '),
    );
    expect(transferStep.durationMinutes, 0);
    expect(transferStep.instructions, contains('not included'));
  });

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
        distanceKm: 4.5,
        boardingStop: '',
        alightingStop: '',
      );
      final bus = rules.quote(
        mode: 'City bus (PUB)',
        distanceKm: 5.5,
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

      expect(jeepney?.regular, 15);
      expect(jeepney?.student, 12);
      expect(jeepney?.senior, 12);
      expect(jeepney?.pwd, 12);
      expect(bus?.regular, 16.25);
      expect(bus?.student, 13);
      expect(lrt1?.regular, greaterThan(lrt1!.student!));
      expect(lrt2?.regular, lrt2?.student);
      expect(lrt2?.effectiveDate, '2026-03-23');
    },
  );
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

const _fareConfig = '''
{
  "modes": {
    "jeepney": {
      "verified": true,
      "base_fare": 14,
      "base_km": 4,
      "per_km": 2,
      "discounted_base_fare": 11.2,
      "discounted_per_km": 1.6,
      "round_to": 0.25,
      "effective": "2026-09-28",
      "source": "fixture",
      "note": "Traditional jeepney estimate."
    },
    "bus": {
      "verified": true,
      "base_fare": 15,
      "base_km": 5,
      "per_km": 2.49,
      "discounted_base_fare": 12,
      "discounted_per_km": 1.99,
      "round_to": 0.25,
      "effective": "2026-09-28",
      "source": "fixture"
    }
  }
}
''';
