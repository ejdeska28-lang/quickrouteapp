import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/local_gtfs_planner.dart';
import 'package:quickroute/data/place_repository.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture_gtfs_planner.dart';
import 'support/fake_route_geometry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Find routes opens ranked cards and route steps', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = QuickRouteState(
      routeGeometryService: FakeRouteGeometryService(),
      gtfsLoader: loadFixtureGtfsPlanner,
      clock: () => DateTime(2026, 6, 1, 6),
    );
    final origin = Place(
      id: 'origin',
      name: 'Origin',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.56, 120.98),
    );
    final destination = Place(
      id: 'destination',
      name: 'Destination',
      area: 'Manila',
      type: PlaceType.stop,
      location: const LatLng(14.57, 120.98),
    );
    var showResults = false;
    await tester.pumpWidget(
      QuickRouteScope(
        notifier: state,
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () => state.setOriginPlace(origin),
                        child: const Text('Select From'),
                      ),
                      TextButton(
                        onPressed: () => state.setDestinationPlace(destination),
                        child: const Text('Select To'),
                      ),
                      TextButton(
                        onPressed: () => setState(() => showResults = true),
                        child: const Text('Find routes'),
                      ),
                    ],
                  ),
                  if (showResults)
                    const Expanded(child: TripDetailsSheet(docked: true)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select From'));
    await tester.tap(find.text('Select To'));
    await tester.tap(find.text('Find routes'));
    await tester.pump();

    expect(state.routes, isNotEmpty);
    expect(
      state.routes
          .where(
            (route) => route.legs.any((leg) => leg.transportMode != 'Walk'),
          )
          .every((route) => route.dataSource == LocalGtfsPlanner.dataSource),
      isTrue,
    );
    expect(find.text('Optimal · Recommended'), findsOneWidget);
    expect(find.text('Fastest'), findsOneWidget);
    expect(find.text('Cheapest'), findsOneWidget);
    expect(find.textContaining('2013–2015'), findsAtLeastNWidgets(1));

    await tester.tap(find.text('Optimal · Recommended'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('All routes'), findsOneWidget);
    expect(find.text('Trip timeline'), findsOneWidget);
    expect(find.text('Fare comparison'), findsOneWidget);
    expect(
      find.textContaining('fixture · Effective 2026-09-28'),
      findsOneWidget,
    );
    expect(find.textContaining('not live service or traffic'), findsOneWidget);
    expect(
      find.text('Start · ${state.selectedRoute.originPlace!.name}'),
      findsOneWidget,
    );
  });

  testWidgets('route leg chips fit a narrow details panel', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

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
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 260,
                height: 800,
                child: const TripDetailsSheet(docked: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Jeepney'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
