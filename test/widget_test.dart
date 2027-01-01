import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/map_config.dart';
import 'package:quickroute/main.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/screens/location_search_screen.dart';
import 'package:quickroute/screens/map_screen.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_places.dart';
import 'package:quickroute/services/current_location_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_gtfs_planner.dart';
import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows an interactive EAC Manila map with attribution', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const QuickRouteApp());
    await tester.pump();

    expect(find.text('QuickRoute'), findsOneWidget);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Zoom out'), findsOneWidget);
    expect(find.byTooltip('Find my location'), findsOneWidget);
    expect(find.text(MapConfig.attribution), findsOneWidget);
    expect(find.text('EAC Manila'), findsWidgets);

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(map.options.initialCenter, MapConfig.eacManila);
    expect(map.options.initialZoom, MapConfig.initialZoom);
    expect(
      map.options.interactionOptions.flags,
      InteractiveFlag.all & ~InteractiveFlag.rotate,
    );
    expect(map.options.keepAlive, isTrue);
    expect(map.options.onTap, isNotNull);
    expect(map.options.onLongPress, isNotNull);

    final tileLayer = map.children.whereType<TileLayer>().single;
    expect(tileLayer.urlTemplate, MapConfig.tileUrlTemplate);
    expect(tileLayer.urlTemplate, contains('/light_all/'));
    expect(tileLayer.maxNativeZoom, MapConfig.maxNativeZoom);
    expect(tileLayer.tileBounds, MapConfig.bounds);
    expect(tileLayer.tileBuilder, isNotNull);
    expect(tileLayer.errorTileCallback, isNotNull);

    final markerLayer = map.children.whereType<MarkerLayer>().single;
    expect(markerLayer.markers, isA<List<Marker>>());
  });

  testWidgets('navigation rail adapts to short browser windows', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(987, 264);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const QuickRouteApp());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Settings'), findsOneWidget);
  });

  testWidgets('Search page leaves the open map area hit-testable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const QuickRouteApp());
    await tester.pump();
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final hitResult = tester.hitTestOnBinding(const Offset(900, 420));
    final hitTypes = hitResult.path
        .map((entry) => entry.target.runtimeType.toString())
        .toSet();
    expect(hitTypes.contains('RenderPointerListener'), isTrue);
  });

  testWidgets('route camera fit keeps both selected endpoints visible', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
    );
    addTearDown(state.dispose);
    await state.transitDataReady;
    final origin = Place(
      id: 'origin',
      name: 'North Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.56, 120.98),
    );
    final destination = Place(
      id: 'destination',
      name: 'South Terminal',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.57, 120.98),
    );
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    final controller = MapController();

    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: QuickRouteMapScreen(
              showNavigationChrome: false,
              mapController: controller,
              leftPanelWidth: 400,
              rightPanelWidth: 0,
              bottomPanelFraction: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final bounds = controller.camera.visibleBounds;
    for (final point in [origin.location, destination.location]) {
      expect(
        point.latitude,
        inInclusiveRange(bounds.southWest.latitude, bounds.northEast.latitude),
      );
      expect(
        point.longitude,
        inInclusiveRange(
          bounds.southWest.longitude,
          bounds.northEast.longitude,
        ),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows current location and recenters the map', (tester) async {
    const location = LatLng(14.5901, 120.9912);
    final service = _FakeCurrentLocationService(
      onGetCurrentLocation: () async => location,
    );
    await _pumpMap(tester, service);

    await _requestLocation(tester);

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(map.mapController!.camera.center, location);
    final markerLayer = map.children.whereType<MarkerLayer>().single;
    expect(
      markerLayer.markers.map((marker) => marker.point),
      contains(location),
    );
    expect(service.locationRequests, 1);
  });

  testWidgets('Home opens the inline trip planner on the first tap', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const QuickRouteApp());
    await tester.pump();

    await tester.tap(find.text('Where to?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(InlineLocationSearchField), findsNWidgets(2));
    expect(find.text('Choose destination'), findsWidgets);
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Directions from here'), findsNothing);
    expect(find.text('Directions to here'), findsNothing);
  });

  testWidgets('ordinary map taps do not prompt, long press offers directions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(
          home: QuickRouteMapScreen(showNavigationChrome: false),
        ),
      ),
    );
    await tester.pump();

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    map.options.onTap!(
      const TapPosition(Offset.zero, Offset.zero),
      mockPlaces.firstWhere((place) => place.id == 'eac').location,
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Directions to here'), findsNothing);
    map.options.onLongPress!(
      const TapPosition(Offset.zero, Offset.zero),
      mockPlaces.firstWhere((place) => place.id == 'eac').location,
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('EAC Manila'), findsWidgets);
    expect(find.text('Directions to here'), findsOneWidget);
    await tester.tap(find.text('Directions to here'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.destinationPlace?.id, 'eac');
  });

  testWidgets('approximate transit geometry is disclosed and not drawn', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    addTearDown(state.dispose);
    await state.transitDataReady;
    state
      ..setOriginPlace(
        Place(
          id: 'origin',
          name: 'Origin',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.56, 120.98),
        ),
      )
      ..setDestinationPlace(
        Place(
          id: 'destination',
          name: 'Destination',
          area: 'Manila',
          type: PlaceType.stop,
          location: const LatLng(14.57, 120.98),
        ),
      );
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(
          home: QuickRouteMapScreen(showNavigationChrome: false),
        ),
      ),
    );
    await tester.pump();

    expect(state.selectedRoute.legs.single.geometryIsApproximate, isTrue);
    expect(
      state.routeGeometryNotice,
      contains('Transit geometry is unavailable'),
    );
    expect(
      tester
          .widgetList<PolylineLayer>(find.byType(PolylineLayer))
          .expand((layer) => layer.polylines),
      isEmpty,
    );
  });

  testWidgets('route pins expose change and remove actions', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
    );
    final origin = mockPlaces.firstWhere((place) => place.id == 'sampaloc');
    final destination = mockPlaces.firstWhere((place) => place.id == 'eac');
    state
      ..setOriginPlace(origin)
      ..setDestinationPlace(destination);
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: const MaterialApp(
          home: QuickRouteMapScreen(showNavigationChrome: false),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    final markers = tester
        .widget<MarkerLayer>(find.byType(MarkerLayer))
        .markers;
    expect(markers.any((marker) => marker.point == origin.location), isTrue);
    expect(
      markers.any((marker) => marker.point == destination.location),
      isTrue,
    );
    final originPin = tester.widget<Container>(
      find.byKey(const ValueKey('map-screen-endpoint-pin-A')),
    );
    final destinationPin = tester.widget<Container>(
      find.byKey(const ValueKey('map-screen-endpoint-pin-B')),
    );
    expect(
      (originPin.decoration! as BoxDecoration).color,
      const Color(0xFF00695C),
    );
    expect(
      (destinationPin.decoration! as BoxDecoration).color,
      const Color(0xFFB54708),
    );
    map.mapController!.move(origin.location, 15);
    await tester.pump(const Duration(milliseconds: 100));
    final originMarker = markers.firstWhere(
      (marker) => marker.point == origin.location,
    );
    await tester.tap(find.byWidget(originMarker.child));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Change'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(state.originPlace, isNull);
    expect(state.destinationPlace?.id, 'eac');
  });

  testWidgets('reports a denied location permission', (tester) async {
    final service = _FakeCurrentLocationService(
      onGetCurrentLocation: () async {
        throw const CurrentLocationFailure(
          LocationFailureReason.permissionDenied,
        );
      },
    );
    await _pumpMap(tester, service);

    await _requestLocation(tester);

    expect(
      find.text('Location permission was denied. Allow access and try again.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'offers app settings when location permission is permanently denied',
    (tester) async {
      final service = _FakeCurrentLocationService(
        onGetCurrentLocation: () async {
          throw const CurrentLocationFailure(
            LocationFailureReason.permissionDeniedForever,
          );
        },
      );
      await _pumpMap(tester, service);

      await _requestLocation(tester);
      expect(find.text('App settings'), findsOneWidget);

      await tester.tap(find.text('App settings'));
      await tester.pump();

      expect(service.appSettingsRequests, 1);
    },
  );

  testWidgets('offers location settings when location services are off', (
    tester,
  ) async {
    final service = _FakeCurrentLocationService(
      onGetCurrentLocation: () async {
        throw const CurrentLocationFailure(
          LocationFailureReason.serviceDisabled,
        );
      },
    );
    await _pumpMap(tester, service);

    await _requestLocation(tester);
    expect(find.text('Location settings'), findsOneWidget);

    await tester.tap(find.text('Location settings'));
    await tester.pump();

    expect(service.locationSettingsRequests, 1);
  });
}

Future<void> _pumpMap(
  WidgetTester tester,
  CurrentLocationService service,
) async {
  SharedPreferences.setMockInitialValues({});
  final state = QuickRouteState(
    routeGeometryService: FakeRouteGeometryService(),
  );
  await tester.pumpWidget(
    QuickRouteScope(
      notifier: state,
      child: MaterialApp(
        home: QuickRouteMapScreen(
          locationService: service,
          showNavigationChrome: false,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _requestLocation(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Find my location'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

class _FakeCurrentLocationService implements CurrentLocationService {
  _FakeCurrentLocationService({required this.onGetCurrentLocation});

  final Future<LatLng> Function() onGetCurrentLocation;
  int locationRequests = 0;
  int appSettingsRequests = 0;
  int locationSettingsRequests = 0;

  @override
  Future<LatLng> getCurrentLocation() {
    locationRequests++;
    return onGetCurrentLocation();
  }

  @override
  Future<bool> openAppSettings() async {
    appSettingsRequests++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettingsRequests++;
    return true;
  }
}
