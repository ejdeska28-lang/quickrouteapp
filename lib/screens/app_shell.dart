import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/app_config.dart';
import '../core/map_config.dart';
import '../core/responsive_layout.dart';
import '../core/trip_state.dart';
import 'map_screen.dart';
import 'prototype_screens.dart';
import 'transit_planner_screen.dart';

class QuickRouteAppShell extends StatefulWidget {
  const QuickRouteAppShell({super.key});

  @override
  State<QuickRouteAppShell> createState() => _QuickRouteAppShellState();
}

class _QuickRouteAppShellState extends State<QuickRouteAppShell> {
  final MapController _mapController = MapController();
  final ValueNotifier<int> _selectedIndex = ValueNotifier(0);
  final ValueNotifier<bool> _mapReady = ValueNotifier(false);
  final ValueNotifier<bool> _pinMode = ValueNotifier(false);
  final ValueNotifier<LatLng> _mapCenter = ValueNotifier(MapConfig.manila);
  final GlobalKey<TransitPlannerScreenState> _plannerKey =
      GlobalKey<TransitPlannerScreenState>();
  final GlobalKey<NavigatorState> _shellNavigatorKey =
      GlobalKey<NavigatorState>();

  late final List<Widget?> _pages = [const SizedBox.shrink(), null, null, null];

  void _selectPage(
    int index, {
    bool recenter = true,
    bool focusDestination = false,
  }) {
    _pinMode.value = false;
    _shellNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    _pages[index] ??= _createPage(index);
    _selectedIndex.value = index;
    if (index == 0 && recenter) {
      QuickRouteScope.of(context).recenterHomeMap();
    } else if (index == 1 && focusDestination) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _plannerKey.currentState?.focusDestination();
      });
    }
  }

  void _openSearch() => _selectPage(1, focusDestination: true);

  void _changeEndpoint(bool isOrigin) {
    _selectPage(1, recenter: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _plannerKey.currentState?.selectLocation(isOrigin: isOrigin);
    });
  }

  KeyEventResult _handleGlobalKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.slash) {
      return KeyEventResult.ignored;
    }
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    if (_selectedIndex.value == 1) {
      _plannerKey.currentState?.focusDestination();
    } else {
      _openSearch();
    }
    return KeyEventResult.handled;
  }

  Widget _createPage(int index) => switch (index) {
    1 => TransitPlannerScreen(
      key: _plannerKey,
      showNavigationChrome: false,
      mapController: _mapController,
      mapReady: _mapReady,
      mapCenter: _mapCenter,
      pinMode: _pinMode,
    ),
    2 => AccountScreen(
      onPlanTrip: _openSearch,
      onViewTrip: () => _selectPage(0, recenter: false),
    ),
    3 => const SettingsScreen(),
    _ => const SizedBox.shrink(),
  };

  List<Widget> get _stackChildren => [
    for (final page in _pages) page ?? const SizedBox.shrink(),
  ];

  Widget _mapHost(int index, {required bool pinMode}) {
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final contentWidth = quickRouteContentWidth(viewportWidth);
    final layout = quickRouteLayoutFor(contentWidth);
    final phone = layout == QuickRouteLayout.phone;
    final planner = index == 1;
    final home = index == 0;
    final leftPanelWidth = planner && !pinMode && layout == QuickRouteLayout.web
        ? 400.0
        : 0.0;
    final rightPanelWidth = pinMode
        ? 0.0
        : home
        ? layout == QuickRouteLayout.web
              ? 400.0
              : 0.0
        : 0.0;
    final bottomPanelFraction = planner && !pinMode
        ? phone
              ? 0.75
              : layout == QuickRouteLayout.tablet
              ? 0.60
              : 0.0
        : 0.0;

    return QuickRouteMapScreen(
      key: const ValueKey('shell-map'),
      showNavigationChrome: false,
      onPlanTrip: _openSearch,
      mapController: _mapController,
      contentWidth: contentWidth,
      showHomeContent: home,
      leftPanelWidth: leftPanelWidth,
      rightPanelWidth: rightPanelWidth,
      bottomPanelFraction: bottomPanelFraction,
      cameraFitEnabled: index < 2 && !pinMode,
      showMapControls: !pinMode,
      pinMode: pinMode,
      onMapReadyChanged: (ready) => _mapReady.value = ready,
      onCameraChanged: (center) => _mapCenter.value = center,
      onChangeEndpoint: _changeEndpoint,
    );
  }

  Route<void> _buildShellRoute(RouteSettings settings) =>
      PageRouteBuilder<void>(
        settings: settings,
        opaque: false,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => SizedBox.expand(
          child: ValueListenableBuilder<int>(
            valueListenable: _selectedIndex,
            builder: (context, index, _) {
              _pages[index] ??= _createPage(index);
              return IndexedStack(index: index, children: _stackChildren);
            },
          ),
        ),
      );

  Widget _buildRail({required int selectedIndex, required double width}) {
    Widget destinationItem(
      ({int index, String label, IconData icon, IconData selectedIcon})
      destination, {
      required bool showLabel,
    }) => _RailDestination(
      label: destination.label,
      icon: destination.icon,
      selectedIcon: destination.selectedIcon,
      selected: selectedIndex == destination.index,
      extended: false,
      showLabel: showLabel,
      onTap: () => _selectPage(destination.index),
    );

    return Container(
      width: width,
      color: const Color(AppConfig.shellSurfaceColor),
      padding: const EdgeInsets.symmetric(
        horizontal: AppConfig.spacing8,
        vertical: AppConfig.spacing12,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 420;
          return Column(
            children: [
              Container(
                height: 48,
                width: 48,
                decoration: BoxDecoration(
                  color: const Color(AppConfig.primaryColor),
                  borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'QR',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                  ),
                ),
              ),
              SizedBox(height: compact ? 8 : 20),
              if (compact)
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final destination in _destinations)
                          destinationItem(destination, showLabel: false),
                      ],
                    ),
                  ),
                )
              else ...[
                for (final destination in _destinations.take(3))
                  destinationItem(destination, showLabel: true),
                const Spacer(),
                destinationItem(_destinations.last, showLabel: true),
              ],
            ],
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _selectedIndex.dispose();
    _mapReady.dispose();
    _pinMode.dispose();
    _mapCenter.dispose();
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final hasRail = quickRouteUsesRail(constraints.maxWidth);
      final contentWidth = quickRouteContentWidth(constraints.maxWidth);
      final layout = quickRouteLayoutFor(contentWidth);
      final phone = layout == QuickRouteLayout.phone;
      final railWidth = hasRail ? AppConfig.railWidth : 0.0;

      return Scaffold(
        body: SafeArea(
          child: Focus(
            onKeyEvent: _handleGlobalKey,
            child: Row(
              children: [
                if (hasRail)
                  SizedBox(
                    width: railWidth,
                    child: ValueListenableBuilder<int>(
                      valueListenable: _selectedIndex,
                      builder: (context, index, _) =>
                          _buildRail(selectedIndex: index, width: railWidth),
                    ),
                  ),
                if (hasRail) const VerticalDivider(width: 1),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, _) => Stack(
                      children: [
                        Positioned.fill(
                          child: ValueListenableBuilder<bool>(
                            valueListenable: _pinMode,
                            builder: (context, pinMode, _) =>
                                ValueListenableBuilder<int>(
                                  valueListenable: _selectedIndex,
                                  builder: (context, index, _) =>
                                      _mapHost(index, pinMode: pinMode),
                                ),
                          ),
                        ),
                        Positioned.fill(
                          child: ValueListenableBuilder<int>(
                            valueListenable: _selectedIndex,
                            builder: (context, index, _) => IgnorePointer(
                              ignoring: index == 0,
                              child: Navigator(
                                key: _shellNavigatorKey,
                                onGenerateRoute: _buildShellRoute,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: phone || !hasRail
            ? ValueListenableBuilder<int>(
                valueListenable: _selectedIndex,
                builder: (context, index, _) => NavigationBar(
                  selectedIndex: index,
                  onDestinationSelected: _selectPage,
                  height: AppConfig.bottomNavigationHeight,
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  destinations: [
                    for (final destination in _destinations)
                      NavigationDestination(
                        icon: Icon(destination.icon),
                        selectedIcon: Icon(destination.selectedIcon),
                        label: destination.label,
                      ),
                  ],
                ),
              )
            : null,
      );
    },
  );
}

const _destinations = [
  (
    index: 0,
    label: 'Home',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
  ),
  (
    index: 1,
    label: 'Search',
    icon: Icons.search_outlined,
    selectedIcon: Icons.search,
  ),
  (
    index: 2,
    label: 'Account',
    icon: Icons.person_outline,
    selectedIcon: Icons.person,
  ),
  (
    index: 3,
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  ),
];

class _RailDestination extends StatefulWidget {
  const _RailDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.extended,
    required this.showLabel,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final bool extended;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  State<_RailDestination> createState() => _RailDestinationState();
}

class _RailDestinationState extends State<_RailDestination> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) {
    final foreground = widget.selected
        ? const Color(AppConfig.primaryColor)
        : const Color(AppConfig.surfaceTextColor);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Tooltip(
        message: widget.label,
        child: Semantics(
          button: true,
          selected: widget.selected,
          label: widget.label,
          child: Focus(
            onFocusChange: (focused) => setState(() => _hasFocus = focused),
            child: Material(
              color: widget.selected
                  ? const Color(AppConfig.navActiveColor)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                focusColor: const Color(0x337A1226),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  constraints: BoxConstraints(
                    minHeight: widget.showLabel && !widget.extended ? 68 : 52,
                    minWidth: 48,
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.extended ? 16 : 8,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                    border: _hasFocus
                        ? Border.all(
                            color: const Color(AppConfig.primaryColor),
                            width: 2,
                          )
                        : null,
                  ),
                  child: widget.extended
                      ? Row(
                          children: [
                            Icon(
                              widget.selected
                                  ? widget.selectedIcon
                                  : widget.icon,
                              color: foreground,
                            ),
                            const SizedBox(width: 12),
                            Text(
                              widget.label,
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        )
                      : widget.showLabel
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              widget.selected
                                  ? widget.selectedIcon
                                  : widget.icon,
                              color: foreground,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              widget.label,
                              style: TextStyle(
                                color: foreground,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        )
                      : Icon(
                          widget.selected ? widget.selectedIcon : widget.icon,
                          color: foreground,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
