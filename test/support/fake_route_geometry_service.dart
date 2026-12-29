import 'package:latlong2/latlong.dart';
import 'package:quickroute/services/osrm_routing_service.dart';

class FakeRouteGeometryService implements RouteGeometryService {
  FakeRouteGeometryService({
    this.failureMessage,
    this.distanceMeters = 100,
    this.durationSeconds = 60,
  });

  final String? failureMessage;
  final double distanceMeters;
  final double durationSeconds;
  final profiles = <OsrmProfile>[];

  @override
  Future<OsrmRouteResult> route({
    required LatLng origin,
    required LatLng destination,
    required OsrmProfile profile,
  }) async {
    profiles.add(profile);
    if (failureMessage case final message?) {
      throw OsrmRoutingException(message);
    }
    return OsrmRouteResult(
      geometry: [origin, destination],
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
    );
  }
}
