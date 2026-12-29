import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/app_config.dart';
import '../core/trip_state.dart';
import '../data/place_repository.dart';
import '../features/trip/trip_details_sheet.dart';
import 'location_search_screen.dart';
import 'prototype_screens.dart';

class TransitPlannerScreen extends StatefulWidget {
  const TransitPlannerScreen({
    super.key,
    this.showNavigationChrome = true,
    this.mapController,
    this.mapReady,
    this.mapCenter,
    this.pinMode,
    this.repository,
  });

  final bool showNavigationChrome;
  final MapController? mapController;
  final ValueListenable<bool>? mapReady;
  final ValueListenable<LatLng>? mapCenter;
  final ValueNotifier<bool>? pinMode;
  final PlaceRepository? repository;

  @override
  TransitPlannerScreenState createState() => TransitPlannerScreenState();
}

class TransitPlannerScreenState extends State<TransitPlannerScreen> {
  bool _showTripDetails = true;
  final GlobalKey<InlineLocationSearchFieldState> _originSearchKey =
      GlobalKey<InlineLocationSearchFieldState>();
  final GlobalKey<InlineLocationSearchFieldState> _destinationSearchKey =
      GlobalKey<InlineLocationSearchFieldState>();

  void focusDestination() {
    selectLocation(isOrigin: false);
  }

  void selectLocation({required bool isOrigin}) {
    final key = isOrigin ? _originSearchKey : _destinationSearchKey;
    key.currentState?.focusSearch();
  }

  void _onPlaceSelected({required bool isOrigin, required Place place}) {
    final state = QuickRouteScope.of(context);
    if (isOrigin) {
      state.setOriginPlace(place);
    } else {
      state.setDestinationPlace(place);
    }
    setState(() {
      _showTripDetails = state.hasPlannedTrip;
    });
    final nextField = state.originPlace == null
        ? _originSearchKey
        : state.destinationPlace == null
        ? _destinationSearchKey
        : null;
    if (nextField != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        nextField.currentState?.focusSearch();
      });
    }
  }

  void _showRouteResults() {
    setState(() => _showTripDetails = true);
  }

  void _startNavigation() {
    QuickRouteScope.of(context).startNavigation();
  }

  void _selectNavigationItem(int index) {
    if (index == 0) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    } else if (index == 2) {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const AccountScreen()));
    } else if (index == 3) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    }
  }

  Widget _buildLocationPanel(QuickRouteState state, {required bool compact}) =>
      _LocationPanel(
        state: state,
        compact: compact,
        originSearchKey: _originSearchKey,
        destinationSearchKey: _destinationSearchKey,
        onSelect: _onPlaceSelected,
        onFindRoutes: _showRouteResults,
        mapController: widget.mapController,
        mapReady: widget.mapReady,
        mapCenter: widget.mapCenter,
        pinMode: widget.pinMode,
        repository: widget.repository,
      );

  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    final pinMode = widget.pinMode;
    if (pinMode == null) return _buildScreen(context, state, pinMode: false);
    return ValueListenableBuilder<bool>(
      valueListenable: pinMode,
      builder: (context, isPinMode, _) =>
          _buildScreen(context, state, pinMode: isPinMode),
    );
  }

  Widget _buildScreen(
    BuildContext context,
    QuickRouteState state, {
    required bool pinMode,
  }) {
    final isPhone = MediaQuery.sizeOf(context).width < 700;
    return Offstage(
      offstage: pinMode,
      child: SafeArea(
        child: Column(
          children: [
            AppBar(
              title: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Plan your trip'),
                  Text(
                    'QuickRoute · EAC Manila',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AnimatedBuilder(
                animation: state,
                builder: (context, _) => LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth < 700) {
                      return _buildPhoneLayout(state);
                    }
                    if (constraints.maxWidth < 1200) {
                      return _buildTabletLayout(state);
                    }
                    return _buildDesktopLayout(state);
                  },
                ),
              ),
            ),
            if (widget.showNavigationChrome && isPhone)
              NavigationBar(
                selectedIndex: 1,
                onDestinationSelected: _selectNavigationItem,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home),
                    label: 'Home',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.search_outlined),
                    selectedIcon: Icon(Icons.search),
                    label: 'Search',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.person_outline),
                    selectedIcon: Icon(Icons.person),
                    label: 'Account',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: 'Settings',
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneLayout(QuickRouteState state) => Stack(
    children: [
      if (state.hasPlannedTrip && _showTripDetails)
        Positioned.fill(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.75,
              ),
              child: TripDetailsSheet(
                onClose: () => setState(() => _showTripDetails = false),
                onEditLocation: () =>
                    selectLocation(isOrigin: state.originPlace == null),
                onTryNearbyStops: () => selectLocation(isOrigin: true),
                onWalkPartway: () => selectLocation(isOrigin: false),
                onStartNavigation: _startNavigation,
              ),
            ),
          ),
        )
      else if (state.hasPlannedTrip)
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            onPressed: () => setState(() => _showTripDetails = true),
            icon: const Icon(Icons.route),
            label: const Text('Trip details'),
          ),
        ),
      Positioned.fill(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.75,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _buildLocationPanel(state, compact: true),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _buildTabletLayout(QuickRouteState state) => Stack(
    children: [
      Positioned.fill(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.6,
            ),
            child: TripDetailsSheet(
              onEditLocation: () =>
                  selectLocation(isOrigin: state.originPlace == null),
              onTryNearbyStops: () => selectLocation(isOrigin: true),
              onWalkPartway: () => selectLocation(isOrigin: false),
              onStartNavigation: _startNavigation,
            ),
          ),
        ),
      ),
      Positioned(
        top: 12,
        left: 12,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 340,
            maxHeight: MediaQuery.sizeOf(context).height - 120,
          ),
          child: SingleChildScrollView(
            child: _buildLocationPanel(state, compact: true),
          ),
        ),
      ),
    ],
  );

  Widget _buildDesktopLayout(QuickRouteState state) => Row(
    children: [
      SizedBox(
        width: 400,
        child: Column(
          children: [
            _buildLocationPanel(state, compact: true),
            Expanded(
              child: TripDetailsSheet(
                docked: true,
                onEditLocation: () =>
                    selectLocation(isOrigin: state.originPlace == null),
                onTryNearbyStops: () => selectLocation(isOrigin: true),
                onWalkPartway: () => selectLocation(isOrigin: false),
                onStartNavigation: _startNavigation,
              ),
            ),
          ],
        ),
      ),
      const Expanded(child: IgnorePointer(child: SizedBox.expand())),
    ],
  );
}

class _LocationPanel extends StatelessWidget {
  const _LocationPanel({
    required this.state,
    required this.compact,
    required this.originSearchKey,
    required this.destinationSearchKey,
    required this.onSelect,
    required this.onFindRoutes,
    required this.mapController,
    required this.mapReady,
    required this.mapCenter,
    required this.pinMode,
    required this.repository,
  });

  final QuickRouteState state;
  final bool compact;
  final GlobalKey<InlineLocationSearchFieldState> originSearchKey;
  final GlobalKey<InlineLocationSearchFieldState> destinationSearchKey;
  final void Function({required bool isOrigin, required Place place}) onSelect;
  final VoidCallback onFindRoutes;
  final MapController? mapController;
  final ValueListenable<bool>? mapReady;
  final ValueListenable<LatLng>? mapCenter;
  final ValueNotifier<bool>? pinMode;
  final PlaceRepository? repository;

  @override
  Widget build(BuildContext context) {
    final contents = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Plan a trip',
          style: TextStyle(
            color: Color(AppConfig.darkTextColor),
            fontSize: 16,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        InlineLocationSearchField(
          key: originSearchKey,
          isOrigin: true,
          currentPlace: state.originPlace,
          otherPlace: state.destinationPlace,
          onSelected: (place) => onSelect(isOrigin: true, place: place),
          onClear: () => state.setOriginPlace(null),
          mapController: mapController,
          mapReady: mapReady,
          mapCenter: mapCenter,
          pinMode: pinMode,
          repository: repository,
        ),
        Center(
          child: IconButton.filledTonal(
            tooltip: 'Switch starting point and destination',
            onPressed: state.swapLocations,
            icon: const Icon(Icons.swap_vert),
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          ),
        ),
        InlineLocationSearchField(
          key: destinationSearchKey,
          isOrigin: false,
          currentPlace: state.destinationPlace,
          otherPlace: state.originPlace,
          onSelected: (place) => onSelect(isOrigin: false, place: place),
          onClear: () => state.setDestinationPlace(null),
          mapController: mapController,
          mapReady: mapReady,
          mapCenter: mapCenter,
          pinMode: pinMode,
          repository: repository,
        ),
        if (state.hasPlannedTrip)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text(
              '${(const Distance().as(LengthUnit.Kilometer, state.originPlace!.location, state.destinationPlace!.location)).toStringAsFixed(1)} km between locations',
              style: const TextStyle(
                color: Color(0xFF77747A),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: state.hasPlannedTrip ? onFindRoutes : null,
          icon: const Icon(Icons.route),
          label: const Text('Trip details'),
        ),
        if (!state.hasPlannedTrip)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Choose both points',
              style: TextStyle(color: Color(0xFF77747A), fontSize: 12),
            ),
          ),
        const SizedBox(height: 8),
        PopupMenuButton<String>(
          tooltip: 'Leave now is the default. Choose another time to check the schedule estimate.',
          onSelected: (value) async {
            if (value == 'Choose date & time') {
              final now = DateTime.now();
              final selected = state.selectedDepartureTime;
              final firstDate = DateTime(now.year, now.month, now.day);
              final latestDate = DateTime(2035, 12, 31);
              final initialDate = selected == null
                  ? firstDate
                  : selected.isBefore(firstDate)
                  ? firstDate
                  : selected.isAfter(latestDate)
                  ? latestDate
                  : selected;
              final date = await showDatePicker(
                context: context,
                initialDate: initialDate,
                firstDate: firstDate,
                lastDate: latestDate,
              );
              if (!context.mounted || date == null) return;
              final time = await showTimePicker(
                context: context,
                initialTime:
                    selected == null ||
                        selected.year != date.year ||
                        selected.month != date.month ||
                        selected.day != date.day
                    ? TimeOfDay.now()
                    : TimeOfDay.fromDateTime(selected),
              );
              if (!context.mounted || time == null) return;
              await state.setDepartureTime(
                DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                ),
              );
            } else {
              await state.setDepartureChoice(value);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: 'Leave now',
              child: Text('Leave now · default'),
            ),
            PopupMenuItem(
              value: 'Choose date & time',
              child: Text('Choose date & time'),
            ),
          ],
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFE9E5E5)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.schedule_outlined,
                  size: 18,
                  color: Color(0xFF963F4C),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Leave at',
                  style: TextStyle(
                    color: Color(0xFF77747A),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    state.departureChoice,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF252326),
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const Icon(Icons.expand_more, color: Color(0xFF77747A)),
              ],
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(left: 4, top: 4),
          child: Text(
            'Default: leave now · schedule estimate only',
            style: TextStyle(color: Color(0xFF5C4C46), fontSize: 11),
          ),
        ),
      ],
    );

    final panel = Material(
      color: const Color(0xFFFAF9F6),
      elevation: compact ? 4 : 0,
      borderRadius: BorderRadius.circular(compact ? 18 : 0),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? 12 : 20),
        decoration: BoxDecoration(
          border: compact
              ? null
              : const Border(right: BorderSide(color: Color(0xFFE9E5E5))),
          borderRadius: BorderRadius.circular(compact ? 18 : 0),
        ),
        child: compact
            ? contents
            : SafeArea(
                bottom: false,
                child: SingleChildScrollView(child: contents),
              ),
      ),
    );
    return compact ? panel : SizedBox.expand(child: panel);
  }
}
