import 'package:latlong2/latlong.dart';
import 'package:quickroute/services/osrm_routing_service.dart';

class FakeRouteGeometryService implements RouteGeometryService {
  FakeRouteGeometryService({this.failureMessage});

  final String? failureMessage;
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
      distanceMeters: 100,
      durationSeconds: 60,
    );
  }
}
