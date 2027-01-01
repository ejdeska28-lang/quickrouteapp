import 'package:quickroute/data/local_gtfs_planner.dart';

Future<LocalGtfsPlanner> loadFixtureGtfsPlanner() async =>
    LocalGtfsPlanner.fromCsvTexts(
      stops: '''
stop_id,stop_name,stop_lat,stop_lon
A,North Terminal,14.56,120.98
B,South Terminal,14.57,120.98
''',
      routes: '''
route_id,route_short_name,route_long_name
J1,J1,Jeepney line
''',
      trips: '''
trip_id,route_id
J1_1,J1
''',
      stopTimes: '''
trip_id,stop_sequence,stop_id,arrival_time,departure_time
J1_1,1,A,00:00:00,00:00:00
J1_1,2,B,00:15:00,00:15:00
''',
      frequencies: '''
trip_id,start_time,end_time,headway_secs,exact_times
J1_1,05:00:00,07:00:00,600,0
''',
      routeModes: '''
route_id,mode
J1,jeepney
''',
      fareConfig: '''
{
  "modes": {},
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
    }
  }
}
''',
    );
