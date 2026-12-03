import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickroute/core/trip_state.dart';
import 'package:quickroute/data/mock_places.dart';
import 'package:quickroute/features/trip/trip_details_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
                        onPressed: () => state.setOriginPlace(
                          mockPlaces.firstWhere(
                            (place) => place.id == 'sampaloc',
                          ),
                        ),
                        child: const Text('Select From'),
                      ),
                      TextButton(
                        onPressed: () => state.setDestinationPlace(
                          mockPlaces.firstWhere((place) => place.id == 'eac'),
                        ),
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
    await tester.pumpAndSettle();

    expect(state.routes, hasLength(3));
    expect(find.text('Optimal · Recommended'), findsOneWidget);
    expect(find.text('Fastest'), findsOneWidget);
    expect(find.text('Cheapest'), findsOneWidget);

    await tester.tap(find.text('Optimal · Recommended'));
    await tester.pumpAndSettle();

    expect(find.text('All routes'), findsOneWidget);
    expect(find.text('Time by transport'), findsOneWidget);
    expect(find.text('Fare comparison'), findsOneWidget);
    expect(find.text('Step-by-step'), findsOneWidget);
    expect(find.text(state.selectedRoute.steps.first.title), findsOneWidget);
  });
}
