import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../core/app_config.dart';
import '../../core/map_config.dart';
import '../../core/trip_state.dart';
import '../../data/lrt1_service_hours_reference.dart';
import '../../data/mock_places.dart';
import '../../data/mock_routes.dart' show RouteOption, Segment;
import '../../data/transit_fare_rules.dart' show FareRange;

class TripDetailsSheet extends StatefulWidget {
  const TripDetailsSheet({
    super.key,
    this.onEditLocation,
    this.onStartNavigation,
    this.onClose,
    this.onTryNearbyStops,
    this.onWalkPartway,
    this.docked = false,
  });

  final VoidCallback? onEditLocation;
  final VoidCallback? onStartNavigation;
  final VoidCallback? onClose;
  final VoidCallback? onTryNearbyStops;
  final VoidCallback? onWalkPartway;
  final bool docked;

  @override
  State<TripDetailsSheet> createState() => _TripDetailsSheetState();
}

class _TripDetailsSheetState extends State<TripDetailsSheet> {
  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final tabletSheet = !widget.docked && width >= 700;
    final panel = !widget.docked && width < 1200
        ? _buildPhoneSheet(state, tablet: tabletSheet)
        : _buildDockedPanel(state);
    return Focus(
      autofocus: state.showRouteDetails,
      onKeyEvent: (_, event) {
        if (state.showRouteDetails &&
            event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          state.showRouteList();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: panel,
    );
  }

  Widget _buildPhoneSheet(QuickRouteState state, {required bool tablet}) =>
      DraggableScrollableSheet(
        initialChildSize: state.hasActiveTrip
            ? tablet
                  ? 0.68
                  : 0.50
            : tablet
            ? 0.42
            : 0.30,
        minChildSize: tablet ? 0.24 : 0.18,
        maxChildSize: tablet
            ? state.hasActiveTrip
                  ? 0.96
                  : 0.80
            : state.hasActiveTrip
            ? 0.92
            : 0.55,
        snap: !state.reduceMotion,
        snapSizes: state.reduceMotion
            ? null
            : tablet
            ? state.hasActiveTrip
                  ? const [0.24, 0.68, 0.96]
                  : const [0.24, 0.42, 0.80]
            : state.hasActiveTrip
            ? const [0.18, 0.50, 0.92]
            : const [0.18, 0.30, 0.55],
        builder: (context, scrollController) => AnimatedBuilder(
          animation: state,
          builder: (context, _) => Material(
            elevation: 8,
            color: const Color(0xFFFFF9F0),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _panelHeader(mobile: true),
                const Divider(height: 1, thickness: 1),
                Expanded(
                  child: CustomScrollView(
                    controller: scrollController,
                    slivers: [
                      if (state.hasActiveTrip) ...[
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          sliver: SliverToBoxAdapter(
                            child: _selectedSection(state),
                          ),
                        ),
                      ] else
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                            child: _noTripContent(state),
                          ),
                        ),
                    ],
                  ),
                ),
                if (state.hasActiveTrip && state.showRouteDetails)
                  _StickySaveFooter(state: state),
              ],
            ),
          ),
        ),
      );

  Widget _buildDockedPanel(QuickRouteState state) => AnimatedBuilder(
    animation: state,
    builder: (context, _) => Material(
      color: const Color(0xFFFFF9F0),
      elevation: 4,
      child: Column(
        children: [
          _panelHeader(mobile: false),
          const Divider(height: 1, thickness: 1),
          if (state.hasActiveTrip) ...[
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: [_selectedSection(state)],
              ),
            ),
            if (state.showRouteDetails) _StickySaveFooter(state: state),
          ] else
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: _noTripContent(state),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _noTripContent(QuickRouteState state) {
    final transitError = state.transitDataError;
    if (state.hasPlannedTrip && state.isApiRouteLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('Checking backend transit routes…')),
          ],
        ),
      );
    }
    if (state.apiRouteNotice != null) {
      return _NoTripState(
        hasPlannedTrip: true,
        message: state.apiRouteNotice,
        onEditLocation: widget.onEditLocation,
        onClearTrip: state.clearTrip,
        onTryNearbyStops: widget.onTryNearbyStops ?? widget.onEditLocation,
        onWalkPartway: widget.onWalkPartway ?? widget.onEditLocation,
      );
    }
    if (state.hasPlannedTrip && state.isTransitDataLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Loading local GTFS routes and fare rules…'),
          ],
        ),
      );
    }
    if (state.hasPlannedTrip && transitError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Transit data unavailable: $transitError'),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: state.retryTransitData,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry loading transit data'),
          ),
        ],
      );
    }
    return _NoTripState(
      hasPlannedTrip: state.hasPlannedTrip,
      onEditLocation: widget.onEditLocation,
      onClearTrip: state.clearTrip,
      onTryNearbyStops: widget.onTryNearbyStops ?? widget.onEditLocation,
      onWalkPartway: widget.onWalkPartway ?? widget.onEditLocation,
    );
  }

  Widget _panelHeader({required bool mobile}) => Container(
    color: const Color(0xFFFFF9F0),
    padding: EdgeInsets.fromLTRB(16, mobile ? 8 : 18, 12, 12),
    child: Row(
      children: [
        if (mobile)
          Container(
            width: 40,
            height: 5,
            margin: const EdgeInsets.only(right: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF887775),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        const Expanded(
          child: Text(
            'Trip Details',
            style: TextStyle(
              color: Color(0xFF35252A),
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        if (mobile && widget.onClose != null)
          IconButton(
            tooltip: 'Close trip details',
            onPressed: widget.onClose,
            icon: const Icon(Icons.close),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          ),
      ],
    ),
  );

  Widget _selectedSection(QuickRouteState state) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _routeSourceStatus(state),
      if (!widget.docked && MediaQuery.sizeOf(context).width < 1200)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            MapConfig.attribution,
            style: const TextStyle(color: Color(0xFF77747A), fontSize: 11),
          ),
        ),
      if (state.isRouteGeometryLoading)
        const Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: LinearProgressIndicator(),
        ),
      if (state.routeGeometryNotice case final notice?)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            notice,
            style: const TextStyle(color: Color(0xFF963F4C), fontSize: 12),
          ),
        ),
      state.showRouteDetails
          ? RouteDetailView(state: state)
          : RouteCardList(state: state),
    ],
  );

  Widget _routeSourceStatus(QuickRouteState state) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Route source: ${state.routeSource}',
          style: const TextStyle(
            color: Color(0xFF887775),
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (state.isApiRouteLoading)
          Text(
            state.hasTransitOptions
                ? 'Refreshing available routes…'
                : 'Checking for available transit routes…',
            style: const TextStyle(color: Color(0xFF887775), fontSize: 12),
          ),
        if (state.apiRouteNotice case final notice?)
          Semantics(
            liveRegion: true,
            child: Text(
              notice,
              style: const TextStyle(color: Color(0xFF5C4C46), fontSize: 12),
            ),
          ),
        if (state.hasTransitOptions) ...[
          const SizedBox(height: 8),
          _DataEstimateNotice(state: state),
        ],
      ],
    ),
  );
}

class _DataEstimateNotice extends StatelessWidget {
  const _DataEstimateNotice({required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) => _ExpandableEstimateNotice(state: state);
}

class _ExpandableEstimateNotice extends StatefulWidget {
  const _ExpandableEstimateNotice({required this.state});

  final QuickRouteState state;

  @override
  State<_ExpandableEstimateNotice> createState() =>
      _ExpandableEstimateNoticeState();
}

class _ExpandableEstimateNoticeState extends State<_ExpandableEstimateNotice> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
    decoration: BoxDecoration(
      color: const Color(0xFFF8F3EC),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xFFE9E5E5)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '2013–2015 schedule estimates; current service is unconfirmed.',
                style: TextStyle(
                  color: Color(0xFF5C4C46),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: _expanded ? 'Hide estimate details' : 'Why estimates?',
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(
                _expanded ? Icons.expand_less : Icons.info_outline,
                size: 19,
              ),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
        if (_expanded) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(2, 0, 8, 8),
            child: Text(
              'Calendar dates were extended during preparation and do not '
              'prove current service. Official operating hours are not live '
              'departures or service status. Live arrivals are unavailable; '
              'schedules and fares may be outdated.',
              style: TextStyle(
                color: Color(0xFF5C4C46),
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
          if (widget.state.selectedRoute.dataSource case final source?)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 8, 8),
              child: Text(
                source,
                style: const TextStyle(color: Color(0xFF77747A), fontSize: 11),
              ),
            ),
        ],
      ],
    ),
  );
}

class _NoTripState extends StatelessWidget {
  const _NoTripState({
    required this.hasPlannedTrip,
    required this.onEditLocation,
    required this.onClearTrip,
    required this.onTryNearbyStops,
    required this.onWalkPartway,
    this.message,
  });

  final bool hasPlannedTrip;
  final VoidCallback? onEditLocation;
  final VoidCallback onClearTrip;
  final VoidCallback? onTryNearbyStops;
  final VoidCallback? onWalkPartway;
  final String? message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(
        hasPlannedTrip ? Icons.route_outlined : Icons.map_outlined,
        color: const Color(0xFF963F4C),
        size: 30,
      ),
      const SizedBox(height: 8),
      Text(
        hasPlannedTrip ? 'No GTFS routes found' : 'Plan your next trip',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 4),
      Text(
        message ??
            (hasPlannedTrip
                ? 'No matching transit paths were found in the bundled historic feed. '
                      'Try another departure time, enable more transit modes, '
                      'or choose nearby places. You can also increase the '
                      'walking limit in Settings.'
                : 'Choose a starting point and destination to compare nearby transit options.'),
        style: const TextStyle(color: Color(0xFF77747A), height: 1.4),
      ),
      if (!hasPlannedTrip) ...[
        const SizedBox(height: 14),
        _EmptyStep(number: '1', label: 'Choose a starting point'),
        const SizedBox(height: 8),
        _EmptyStep(number: '2', label: 'Choose a destination'),
      ],
      if (hasPlannedTrip) ...[
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: onEditLocation,
          icon: const Icon(Icons.search),
          label: const Text('Edit locations'),
        ),
        TextButton.icon(
          onPressed: onTryNearbyStops,
          icon: const Icon(Icons.near_me_outlined),
          label: const Text('Try nearby stops'),
        ),
        TextButton.icon(
          onPressed: onWalkPartway,
          icon: const Icon(Icons.directions_walk),
          label: const Text('Walk part of the way'),
        ),
        const SizedBox(height: 8),
        TextButton(onPressed: onClearTrip, child: const Text('Clear trip')),
      ],
    ],
  );
}

class _EmptyStep extends StatelessWidget {
  const _EmptyStep({required this.number, required this.label});

  final String number;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      CircleAvatar(
        radius: 16,
        backgroundColor: const Color(0xFFF8E9EB),
        foregroundColor: const Color(0xFF7A1226),
        child: Text(
          number,
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      const SizedBox(width: 10),
      Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ],
  );
}

class RouteCardList extends StatelessWidget {
  const RouteCardList({super.key, required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) {
    if (state.routes.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Text('No matching transit routes were found in the GTFS feed.'),
      );
    }
    final distanceKm = state.selectedRoute.distanceMeters / 1000;
    final routeCount = state.routes.length;
    final routeCountLabel =
        '$routeCount ${routeCount == 1 ? 'route' : 'routes'}';
    final rankedRoutes = state.routes
        .where((route) => _rankingLabels(route.tags).isNotEmpty)
        .take(3)
        .toList(growable: false);
    final primaryRoutes = rankedRoutes.isEmpty
        ? state.routes.take(1).toList(growable: false)
        : rankedRoutes;
    final primaryRouteSet = primaryRoutes.toSet();
    final moreRoutes = state.routes
        .where((route) => !primaryRouteSet.contains(route))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Routes', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          label:
              '$routeCountLabel, ${distanceKm.toStringAsFixed(1)} kilometres',
          child: Text(
            '$routeCountLabel · ${distanceKm.toStringAsFixed(1)}\u00a0km',
            style: const TextStyle(
              color: Color(0xFF35252A),
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'Regular', label: Text('Regular')),
            ButtonSegment(value: 'Student', label: Text('Student')),
            ButtonSegment(value: 'Senior', label: Text('Senior')),
            ButtonSegment(value: 'PWD', label: Text('PWD')),
          ],
          selected: {state.passengerType},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) state.setPassengerType(selection.first);
          },
          style: SegmentedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppConfig.radiusSmall),
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final route in primaryRoutes) _buildRouteCard(route),
        if (moreRoutes.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 4),
            title: Text('More options (${moreRoutes.length})'),
            children: [for (final route in moreRoutes) _buildRouteCard(route)],
          ),
      ],
    );
  }

  Widget _buildRouteCard(DemoRoute route) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: _RouteOptionCard(state: state, route: route),
  );
}

List<String> _rankingLabels(Set<String> rankings) => [
  for (final label in const [
    'Optimal',
    'Fastest',
    'Fastest transit',
    'Cheapest',
    'Lowest estimated fare',
  ])
    if (rankings.contains(label))
      label == 'Cheapest' ? 'Cheapest transit' : label,
];

class _RouteModeBar extends StatelessWidget {
  const _RouteModeBar({required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final entries = <_ModeBarEntry>[];
    for (final segment in route.segments) {
      if (segment.transportMode != 'Walk') {
        final wait = segment.waitMinutes;
        if (wait != null && wait > 0) {
          entries.add(
            _ModeBarEntry(
              label: 'Wait',
              mode: 'Wait',
              durationMinutes: wait,
              durationAvailable: true,
              isWait: true,
            ),
          );
        }
      }
      entries.add(
        _ModeBarEntry(
          label: segment.transportMode == 'Walk'
              ? 'Walk to ${_shortStopName(segment.endName)}'
              : _transportLabel(segment.transportMode),
          mode: segment.transportMode,
          durationMinutes: segment.durationMinutes,
          durationAvailable: segment.durationAvailable,
        ),
      );
    }
    if (entries.isEmpty) return const SizedBox.shrink();
    final totalMinutes = entries.fold<int>(
      0,
      (total, entry) =>
          total + (entry.durationAvailable ? entry.durationMinutes : 0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Row(
            children: [
              for (final entry in entries)
                Expanded(
                  flex:
                      totalMinutes == 0 ||
                          !entry.durationAvailable ||
                          entry.durationMinutes == 0
                      ? 1
                      : entry.durationMinutes,
                  child: Container(height: 8, color: entry.color),
                ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            for (final entry in entries)
              Tooltip(
                message:
                    '${entry.label} · '
                    '${entry.durationAvailable ? '${entry.durationMinutes} min' : 'duration unavailable'}',
                child: Semantics(
                  container: true,
                  label:
                      '${entry.label}, '
                      '${entry.durationAvailable ? '${entry.durationMinutes} minutes' : 'duration unavailable'}',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        entry.isWait
                            ? Icons.schedule
                            : _transportIcon(entry.mode),
                        color: entry.color,
                        size: 15,
                      ),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          '${entry.label} · '
                          '${entry.durationAvailable ? '${entry.durationMinutes} min' : 'N/A'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF5C4C46),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ModeBarEntry {
  const _ModeBarEntry({
    required this.label,
    required this.mode,
    required this.durationMinutes,
    required this.durationAvailable,
    this.isWait = false,
  });

  final String label;
  final String mode;
  final int durationMinutes;
  final bool durationAvailable;
  final bool isWait;

  Color get color => isWait ? const Color(0xFF73666A) : _modeBarColor(mode);
}

class _LateNightServiceNotice extends StatelessWidget {
  const _LateNightServiceNotice();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 16, color: Color(0xFF8A5A16)),
        SizedBox(width: 6),
        Expanded(
          child: Text(
            'Late-night service unconfirmed. Wait time is unknown, so the '
            'arrival estimate excludes any wait.',
            style: TextStyle(
              color: Color(0xFF735322),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class RouteDetailView extends StatelessWidget {
  const RouteDetailView({super.key, required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) {
    final route = state.selectedRoute;
    final rankings = _rankingLabels(route.tags);
    final selectedFare = route.fareForPassenger(state.passengerType);
    final selectedFareLabel = _routeFareLabel(state, route);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: state.showRouteList,
          icon: const Icon(Icons.arrow_back),
          label: const Text('All routes'),
        ),
        Semantics(
          header: true,
          label: route.durationAvailable
              ? '${_routeDisplayTitle(route)}, ${rankings.join(', ')} route. '
                    '${route.totalMinutes} minutes. '
                    'Arrive ${route.arrivalTimeLabel}.'
              : '${_routeDisplayTitle(route)}, ${rankings.join(', ')} route. '
                    'Travel duration and arrival time unavailable.',
          child: Card(
            color: const Color(AppConfig.navActiveColor),
            child: Padding(
              padding: const EdgeInsets.all(AppConfig.spacing16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rankings.isNotEmpty)
                    _RouteStrategyBadge(rankings.join(' · ')),
                  if (rankings.isNotEmpty) const SizedBox(height: 6),
                  Text(
                    _routeDisplayTitle(route),
                    style: const TextStyle(
                      color: Color(0xFF35252A),
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (_routeIdentifiers(route).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Route ${_routeIdentifiers(route).join(' · ')}',
                        style: const TextStyle(
                          color: Color(0xFF887775),
                          fontSize: 11,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    route.durationAvailable
                        ? '${route.totalMinutes} min · $selectedFareLabel · '
                              'Arrive ${route.arrivalTimeLabel}'
                        : 'Duration unavailable · $selectedFareLabel · '
                              'Arrival unavailable',
                    style: const TextStyle(
                      color: Color(0xFF35252A),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _RouteModeBar(route: route),
                  if (route.hasUnconfirmedLateNightService)
                    const _LateNightServiceNotice(),
                  const SizedBox(height: 10),
                  if (route.fareRange?.status == 'unavailable' &&
                      route.fareRange?.note?.trim().isNotEmpty == true)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        route.fareRange!.note!,
                        style: const TextStyle(
                          color: Color(0xFF5C4C46),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  if (selectedFare != null &&
                      route.fareForPassenger('Regular') != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _fareSavingsSummary(
                          route,
                          state.passengerType,
                          selectedFare,
                        ),
                        style: const TextStyle(
                          color: Color(0xFF52785D),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  const Tooltip(
                    message:
                        'Where available, estimated waits before '
                        'boarding and between rides are included. Extra '
                        'walking or time to change platforms is not estimated.',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.info_outline, size: 15),
                        SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Includes available wait estimates; extra '
                            'transfer time is not estimated',
                            style: TextStyle(
                              color: Color(0xFF5C4C46),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('Trip timeline', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        StepList(state: state),
        const SizedBox(height: 8),
        _FareBasisFootnote(route: route, passengerType: state.passengerType),
        _Lrt1ServiceHoursReference(route: route),
      ],
    );
  }
}

class _Lrt1ServiceHoursReference extends StatelessWidget {
  const _Lrt1ServiceHoursReference({required this.route});

  static final Future<Lrt1ServiceHoursReference> _reference =
      Lrt1ServiceHoursReference.loadFromAssets();

  final DemoRoute route;

  @override
  Widget build(BuildContext context) {
    if (!route.legs.any((leg) => leg.transportMode == 'LRT-1')) {
      return const SizedBox.shrink();
    }

    return FutureBuilder<Lrt1ServiceHoursReference>(
      future: _reference,
      builder: (context, snapshot) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('LRT-1 service hours reference'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                snapshot.hasError
                    ? 'Could not load LRT-1 service-hours reference: '
                          '${snapshot.error}'
                    : snapshot.hasData
                    ? snapshot.data!.displayText
                    : 'Loading LRT-1 service-hours reference…',
                style: const TextStyle(
                  color: Color(0xFF5C4C46),
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteOptionCard extends StatelessWidget {
  const _RouteOptionCard({required this.state, required this.route});

  final QuickRouteState state;
  final DemoRoute route;

  @override
  Widget build(BuildContext context) {
    final selected = identical(state.selectedRoute, route);
    final fareLabel = _routeFareLabel(state, route);
    final durationLabel = route.durationAvailable
        ? '${route.totalMinutes} min'
        : 'Duration unavailable';
    final rankings = _rankingLabels(route.tags);
    final accessibleRankings = rankings.isEmpty
        ? 'Alternative route'
        : '${rankings.join(', ')} route';
    return Semantics(
      selected: selected,
      button: true,
      label:
          '${_routeDisplayTitle(route)}. $accessibleRankings. '
          '${selected ? 'Selected. ' : ''}'
          '${route.durationAvailable ? '${route.totalMinutes} minutes' : 'duration unavailable'}, fare $fareLabel, '
          '${route.durationAvailable ? 'arrive ${route.arrivalTimeLabel}' : 'arrival time unavailable'}, '
          '${route.transfers} transfers.',
      child: InkWell(
        onTap: () => state.selectRoute(route),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(AppConfig.spacing16),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFF8E9EB) : const Color(0xFFFFF9F0),
            borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
            border: Border.all(
              color: selected
                  ? const Color(0xFF7A1226)
                  : const Color(0xFFDDCBB7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (rankings.isNotEmpty) ...[
                    Expanded(child: _RouteStrategyBadge(rankings.join(' · '))),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      fareLabel,
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF35252A),
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                durationLabel,
                style: const TextStyle(
                  color: Color(0xFF35252A),
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                _routeDisplayTitle(route),
                style: TextStyle(
                  color: selected
                      ? const Color(0xFF7A1226)
                      : const Color(0xFF887775),
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
              if (_routeIdentifiers(route).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Route ${_routeIdentifiers(route).join(' · ')}',
                    style: const TextStyle(
                      color: Color(0xFF887775),
                      fontSize: 11,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              _RouteModeBar(route: route),
              if (route.hasUnconfirmedLateNightService)
                const _LateNightServiceNotice(),
              const SizedBox(height: 8),
              if (route.fareRange?.status == 'unavailable' &&
                  route.fareRange?.note?.trim().isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    route.fareRange!.note!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF5C4C46),
                      fontSize: 12,
                    ),
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (route.durationAvailable)
                    Text(
                      'Arrive ${route.arrivalTimeLabel}',
                      style: const TextStyle(
                        color: Color(0xFF5C4C46),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  Text(
                    '${route.transfers} '
                    '${route.transfers == 1 ? 'transfer' : 'transfers'}',
                  ),
                  Text('${route.walkingDistance} m walking'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RouteStrategyBadge extends StatelessWidget {
  const _RouteStrategyBadge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final icon = switch (label) {
      _ when label.contains('Optimal') => Icons.star_outline,
      _ when label.contains('Fastest') => Icons.bolt,
      _ => Icons.payments_outlined,
    };
    return Chip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
    );
  }
}

class _FareBasisFootnote extends StatelessWidget {
  const _FareBasisFootnote({required this.route, required this.passengerType});

  final DemoRoute route;
  final String passengerType;

  @override
  Widget build(BuildContext context) {
    final details = <String>{};
    final routeFareRange =
        route.fareRangeForPassenger(passengerType) ?? route.fareRange;
    if (routeFareRange != null) {
      details.add(_fareRangeDetails('Route', routeFareRange));
    }
    for (final leg in route.legs) {
      final quote = leg.fareQuote;
      if (quote == null) continue;
      details.add(
        '${quote.source}'
        '${quote.effectiveDate == null ? '' : ' · Effective ${quote.effectiveDate}'}',
      );
      if (quote.note?.trim() case final note? when note.isNotEmpty) {
        details.add(note);
      }
      final fareRange =
          quote.fareRange?.forPassenger(passengerType) ?? quote.fareRange;
      if (fareRange != null) {
        details.add(_fareRangeDetails('Leg', fareRange));
      }
    }
    if (details.isEmpty) {
      details.add('Fare basis details are unavailable for this route.');
    }
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Fare basis'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              details.join('\n'),
              style: const TextStyle(
                color: Color(0xFF5C4C46),
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class ModeList extends StatelessWidget {
  const ModeList({super.key, required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) {
    const modes = [
      (name: 'LRT-1', icon: Icons.train),
      (name: 'LRT-2', icon: Icons.train),
      (name: 'Jeepney', icon: Icons.directions_bus),
      (name: 'City bus (PUB)', icon: Icons.directions_bus_filled),
    ];
    final selectedModes = state.selectedRoute.legs
        .where((leg) => leg.transportMode != 'Walk')
        .map((leg) => leg.transportMode)
        .toSet();
    return Column(
      children: [
        for (final mode in modes) _buildModeCard(state, mode, selectedModes),
      ],
    );
  }

  Widget _buildModeCard(
    QuickRouteState state,
    ({String name, IconData icon}) mode,
    Set<String> selectedModes,
  ) {
    final route = _routeUsingMode(state, mode.name);
    final modeLegs = route?.legs
        .where((leg) => leg.transportMode == mode.name)
        .toList();
    final fares = modeLegs
        ?.map((leg) => leg.fareForPassenger(state.passengerType))
        .toList();
    final passengerFare = fares == null || fares.any((fare) => fare == null)
        ? null
        : fares.fold<double>(0, (sum, fare) => sum + fare!);
    return _ModeCard(
      name: mode.name,
      icon: mode.icon,
      selected: selectedModes.contains(mode.name),
      route: route,
      onTap: route == null ? null : () => state.selectRoute(route),
      passengerFare: passengerFare,
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.name,
    required this.icon,
    required this.selected,
    required this.route,
    required this.onTap,
    required this.passengerFare,
  });

  final String name;
  final IconData icon;
  final bool selected;
  final DemoRoute? route;
  final VoidCallback? onTap;
  final double? passengerFare;

  @override
  Widget build(BuildContext context) {
    final selectedLegs = route?.legs
        .where((leg) => leg.transportMode == name)
        .toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? const Color(0xFFF8E9EB) : null,
      child: ListTile(
        onTap: onTap,
        minTileHeight: 72,
        leading: Icon(icon, color: const Color(0xFF7A1226)),
        title: Text(
          name == 'Jeepney' ? 'Traditional jeepney' : name,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(
          route == null
              ? 'No matching GTFS route'
              : (route!.durationAvailable
                        ? '${route!.estimatedMinutes} min · '
                        : 'Duration unavailable · ') +
                    _modeSegmentSummary(selectedLegs!),
          style: const TextStyle(fontSize: 13, color: Color(0xFF887775)),
        ),
        trailing: route == null || passengerFare == null
            ? const Text('Unavailable')
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _formatFare(passengerFare),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Text(
                    selected ? 'In selected route' : 'Alternative',
                    style: TextStyle(
                      color: selected
                          ? const Color(0xFF7A1226)
                          : const Color(0xFF887775),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class StepList extends StatelessWidget {
  const StepList({super.key, required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) {
    final route = state.selectedRoute;
    final segments = route.segments;
    if (segments.isEmpty) return const SizedBox.shrink();
    final isCurrentLocation = _isCurrentLocation(
      route.originPlace?.id,
      route.originPlace?.name,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < segments.length; index++) ...[
          if (segments[index].transportMode != 'Walk' &&
              (segments[index].waitMinutes ?? 0) > 0)
            _WaitingTimelineRow(
              minutes: segments[index].waitMinutes!,
              isTransfer: segments
                  .take(index)
                  .any((segment) => segment.transportMode != 'Walk'),
            ),
          if (index > 0 &&
              segments[index - 1].transportMode != 'Walk' &&
              segments[index].transportMode != 'Walk')
            _TransferTimelineRow(stopName: segments[index - 1].endName),
          _TimelineSegmentRow(
            state: state,
            placeLabel: index == 0
                ? isCurrentLocation
                      ? 'Current location'
                      : 'Start'
                : '',
            placeName: index == 0
                ? _routePlaceName(
                    id: route.originPlace?.id,
                    name: route.originPlace?.name,
                    location: route.originPlace?.location,
                    fallback: segments[index].startName,
                  )
                : _shortStopName(segments[index - 1].endName),
            segment: segments[index],
            selected: state.selectedLegIndex == index,
            onTap: () => state.selectLeg(index),
          ),
        ],
        _TimelineDestination(
          placeName: _routePlaceName(
            id: route.destinationPlace?.id,
            name: route.destinationPlace?.name,
            location: route.destinationPlace?.location,
            fallback: segments.last.endName,
          ),
        ),
      ],
    );
  }
}

class _TransferTimelineRow extends StatelessWidget {
  const _TransferTimelineRow({required this.stopName});

  final String stopName;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 40, bottom: 8),
    child: Row(
      children: [
        const Icon(Icons.swap_horiz, size: 16, color: Color(0xFF701C2B)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Transfer at ${_shortStopName(stopName)} · extra walking or '
            'station time is not estimated',
            style: const TextStyle(
              color: Color(0xFF5C4C46),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class _WaitingTimelineRow extends StatelessWidget {
  const _WaitingTimelineRow({required this.minutes, required this.isTransfer});

  final int minutes;
  final bool isTransfer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 40, bottom: 8),
    child: Row(
      children: [
        const Icon(Icons.schedule, size: 16, color: Color(0xFF701C2B)),
        const SizedBox(width: 6),
        Text(
          '${isTransfer ? 'Transfer wait' : 'Wait to board'} · $minutes min',
          style: const TextStyle(
            color: Color(0xFF5C4C46),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _TimelineSegmentRow extends StatelessWidget {
  const _TimelineSegmentRow({
    required this.state,
    required this.placeLabel,
    required this.placeName,
    required this.segment,
    required this.selected,
    required this.onTap,
  });

  final QuickRouteState state;
  final String placeLabel;
  final String placeName;
  final Segment segment;
  final bool selected;
  final VoidCallback onTap;

  bool get _isWalking => segment.transportMode == 'Walk';

  String get _line1 => _isWalking ? '' : _rideInstructionName(segment);

  String get _line2 {
    final duration = segment.durationAvailable
        ? '${segment.durationMinutes} min'
        : 'Duration unavailable';
    if (_isWalking) {
      return 'Walk about ${segment.distanceMeters} m to '
          '${_shortStopName(segment.endName)} · $duration';
    }
    final stopCount = segment.stopCount;
    final stopLabel = stopCount == 1 ? 'stop' : 'stops';
    final fareRange = segment.fareQuote?.fareRange?.forPassenger(
      state.passengerType,
    );
    final fareLabel =
        _fareRangeLabel(fareRange) ??
        _formatFare(segment.fareForPassenger(state.passengerType));
    final serviceNote = segment.serviceStatus == 'late_night_unconfirmed'
        ? ' · Late-night service unconfirmed; wait unknown'
        : '';
    return 'Ride $stopCount $stopLabel · $duration · '
        '$fareLabel$serviceNote';
  }

  String get _line3 =>
      _isWalking ? '' : 'Get off at ${_shortStopName(segment.endName)}';

  String get _instruction => [
    if (_line1.isNotEmpty) _line1,
    _line2,
    if (_line3.isNotEmpty) _line3,
  ].join('. ');

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 32,
          child: Column(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: selected
                    ? const Color(0xFF701C2B)
                    : const Color(0xFFF8E9EB),
                foregroundColor: selected
                    ? Colors.white
                    : const Color(0xFF701C2B),
                child: Icon(
                  placeLabel.isNotEmpty
                      ? placeLabel == 'Current location'
                            ? Icons.my_location
                            : Icons.trip_origin
                      : segment.transportMode == 'Walk'
                      ? Icons.directions_walk
                      : _transportIcon(segment.transportMode),
                  size: 15,
                ),
              ),
              Expanded(
                child: Container(width: 2, color: const Color(0xFFE9E5E5)),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  placeLabel.isEmpty ? placeName : '$placeLabel · $placeName',
                  style: const TextStyle(
                    color: Color(0xFF5C4C46),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Semantics(
                  container: true,
                  button: true,
                  selected: selected,
                  label: _instruction,
                  child: InkWell(
                    onTap: onTap,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFFF8E9EB)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? const Color(0xFF963F4C)
                              : const Color(0xFFE9E5E5),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_line1.isNotEmpty)
                            Text(
                              _line1,
                              style: const TextStyle(
                                color: Color(0xFF252326),
                                fontWeight: FontWeight.w800,
                                height: 1.35,
                              ),
                            ),
                          if (_line1.isNotEmpty) const SizedBox(height: 3),
                          Text(
                            _line2,
                            style: const TextStyle(
                              color: Color(0xFF252326),
                              fontWeight: FontWeight.w700,
                              height: 1.35,
                            ),
                          ),
                          if (_line3.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              _line3,
                              style: const TextStyle(
                                color: Color(0xFF252326),
                                fontWeight: FontWeight.w700,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ],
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
  );
}

bool _isCurrentLocation(String? id, String? name) {
  final normalizedId = id?.trim().toLowerCase().replaceAll('_', '-');
  final normalizedName = name?.trim().toLowerCase();
  return const {
        'current-location',
        'my-location',
        'user-location',
      }.contains(normalizedId) ||
      normalizedName == 'current location' ||
      normalizedName == 'my location';
}

class _TimelineDestination extends StatelessWidget {
  const _TimelineDestination({required this.placeName});

  final String placeName;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox(
        width: 32,
        child: CircleAvatar(
          radius: 14,
          backgroundColor: Color(0xFF7A1226),
          foregroundColor: Colors.white,
          child: Icon(Icons.flag_outlined, size: 15),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          'Destination · $placeName',
          style: const TextStyle(
            color: Color(0xFF5C4C46),
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );
}

class _StickySaveFooter extends StatefulWidget {
  const _StickySaveFooter({required this.state});

  final QuickRouteState state;

  @override
  State<_StickySaveFooter> createState() => _StickySaveFooterState();
}

class _StickySaveFooterState extends State<_StickySaveFooter> {
  String? _feedback;
  int _feedbackVersion = 0;

  void _toggleSavedRoute() {
    final wasSaved = widget.state.isRouteSaved(widget.state.selectedRoute);
    widget.state.toggleSavedRoute(widget.state.selectedRoute);
    final version = ++_feedbackVersion;
    setState(() {
      _feedback = wasSaved ? 'Trip removed from saved trips' : 'Trip saved';
    });
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted && version == _feedbackVersion) {
        setState(() => _feedback = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    decoration: const BoxDecoration(
      color: Color(0xFFFFF9F0),
      border: Border(top: BorderSide(color: Color(0xFFE9E5E5))),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_feedback != null) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFF35252A),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _feedback!,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
        FilledButton.icon(
          onPressed: _toggleSavedRoute,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: Icon(
            widget.state.isRouteSaved(widget.state.selectedRoute)
                ? Icons.bookmark_added
                : Icons.bookmark_add_outlined,
          ),
          label: const Text('Save trip'),
        ),
      ],
    ),
  );
}

String _transportLabel(String mode) => switch (mode) {
  'Walk' => 'Walk',
  'Jeepney' || 'Traditional jeepney' => 'Jeepney',
  'City bus (PUB)' => 'City bus',
  'E-jeep' => 'E-jeep',
  _ => mode,
};

String _routeDisplayTitle(RouteOption route) {
  final transitLegs = route.segments.where(
    (segment) => segment.transportMode != 'Walk',
  );
  if (transitLegs.isEmpty) return route.title;
  return transitLegs.map(_rideInstructionName).join(' + ');
}

String _rideInstructionName(Segment segment) {
  final mode = _transportLabel(segment.transportMode);
  final direction = _cleanRouteDirection(segment.direction);
  final routeCode = _cleanRouteDirection(segment.routeCode ?? '');
  final directionKey = _routeNameKey(direction);
  final modeKey = _routeNameKey(mode);
  final routeIdKey = _routeNameKey(segment.routeName);
  final looksLikeRouteId = RegExp(
    r'^[a-z]{1,6}[- ]?\d{1,8}$',
    caseSensitive: false,
  ).hasMatch(direction);
  if (mode == 'Walk' ||
      direction.isEmpty ||
      directionKey == modeKey ||
      directionKey == routeIdKey ||
      looksLikeRouteId) {
    return routeCode.isNotEmpty && _routeNameKey(routeCode) != modeKey
        ? '$mode $routeCode'
        : mode;
  }
  final routeLabel = routeCode.isNotEmpty && _routeNameKey(routeCode) != modeKey
      ? '$mode $routeCode'
      : mode;
  return routeLabel == mode
      ? '$mode via $direction'
      : '$routeLabel · via $direction';
}

String _routeNameKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

String _cleanRouteDirection(String value) =>
    _cleanPlaceText(value, removeStationSuffix: false);

String _shortStopName(String value) =>
    _cleanPlaceText(value, removeStationSuffix: true);

String _cleanPlaceText(String value, {required bool removeStationSuffix}) {
  var result = value
      .trim()
      .replaceFirst(
        RegExp(
          r'^(northbound|southbound|eastbound|westbound)\s*[-–—]\s*',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(
        RegExp(r'\s*,?\s*Intersection(?=,|$)', caseSensitive: false),
        '',
      );
  if (removeStationSuffix) {
    result = result.replaceFirst(
      RegExp(r'\s+Station$', caseSensitive: false),
      '',
    );
  }
  return result.trim().replaceAll(RegExp(r'\s+'), ' ');
}

String _routePlaceName({
  required String? id,
  required String? name,
  required LatLng? location,
  required String fallback,
}) {
  final displayName = _shortStopName(name ?? fallback);
  final isPinnedLocation =
      id?.toLowerCase().startsWith('pin-') == true ||
      displayName.toLowerCase() == 'pinned location';
  if (!isPinnedLocation || location == null) return displayName;

  final nearbyPlaces =
      mockPlaces
          .map(
            (place) => (
              place: place,
              distance: const Distance().as(
                LengthUnit.Meter,
                location,
                place.location,
              ),
            ),
          )
          .where((entry) => entry.distance <= 150)
          .toList()
        ..sort((a, b) => a.distance.compareTo(b.distance));
  if (nearbyPlaces.isEmpty) return displayName;
  return 'Near ${_shortStopName(nearbyPlaces.first.place.name)}';
}

List<String> _routeIdentifiers(RouteOption route) => {
  for (final segment in route.segments)
    if (segment.transportMode != 'Walk')
      if ((segment.routeCode ?? segment.routeName).trim().isNotEmpty &&
          _routeNameKey(segment.routeCode ?? segment.routeName) !=
              _routeNameKey(segment.transportMode))
        (segment.routeCode ?? segment.routeName).trim(),
}.toList(growable: false);

IconData _transportIcon(String mode) => switch (mode) {
  'Walk' => Icons.directions_walk,
  'Jeepney' || 'Traditional jeepney' => Icons.directions_bus,
  'Bus' || 'City bus (PUB)' => Icons.directions_bus_filled,
  _ => Icons.train,
};

DemoRoute? _routeUsingMode(QuickRouteState state, String mode) {
  for (final route in state.modeRoutes) {
    if (route.legs.any((leg) => leg.transportMode == mode)) return route;
  }
  return null;
}

String _modeSegmentSummary(List<TransportLeg> legs) => legs
    .map(
      (leg) =>
          '${_shortStopName(leg.origin)} → ${_shortStopName(leg.destination)}',
    )
    .join(' · ');

Color _modeBarColor(String mode) => switch (mode) {
  'LRT-1' => const Color(0xFF7A1226),
  'LRT-2' => const Color(0xFF55428A),
  'Jeepney' => const Color(0xFF1F5A7A),
  'E-jeep' => const Color(0xFF8A5700),
  'Bus' => const Color(0xFF3D6B45),
  'City bus (PUB)' => const Color(0xFF3D6B45),
  'Walk' => const Color(0xFF77747A),
  _ => const Color(0xFF963F4C),
};

double? _passengerFare(QuickRouteState state, DemoRoute route) =>
    route.fareForPassenger(state.passengerType);

String _formatFare(double? value) =>
    value == null ? 'Fare unavailable' : '₱${value.toStringAsFixed(2)}';

String _routeFareLabel(QuickRouteState state, DemoRoute route) =>
    route.legs.isNotEmpty &&
        route.legs.every((leg) => leg.transportMode == 'Walk')
    ? 'No transit fare'
    : _fareRangeLabel(
            route.fareRangeForPassenger(state.passengerType) ?? route.fareRange,
          ) ??
          _formatFare(_passengerFare(state, route));

String? _fareRangeLabel(FareRange? range) {
  if (range == null || !range.hasAmountRange) return null;
  if (range.status == 'available' && range.minimum == range.maximum) {
    return null;
  }
  final passenger = switch (range.fareBasis['passenger']) {
    'student' => 'Student',
    'senior' => 'Senior',
    'pwd' => 'PWD',
    _ => 'Regular',
  };
  final estimateLabel = range.status == 'provisional'
      ? 'Estimated · Provisional'
      : 'Estimated';
  final currency = range.currency == 'PHP' ? '₱' : '${range.currency ?? ''} ';
  return '$estimateLabel · $passenger $currency'
      '${range.minimum!.toStringAsFixed(2)}–'
      '$currency${range.maximum!.toStringAsFixed(2)}';
}

String _fareRangeDetails(String label, FareRange range) {
  final details = <String>['$label fare range: ${range.status}'];
  final rangeLabel = _fareRangeLabel(range);
  if (rangeLabel != null) {
    details.add(rangeLabel);
  }
  if (range.distanceSource != null || range.distanceStatus != null) {
    details.add(
      'Distance: ${_distanceSourceLabel(range.distanceSource)}'
      ' (${range.distanceStatus ?? 'status unknown'})',
    );
  }
  if (range.fractionalDistanceMethod != null) {
    details.add('Distance method: ${range.fractionalDistanceMethod}');
  }
  final scenarios = range.fareBasis['scenario_schedules'];
  if (scenarios is List) {
    for (final item in scenarios) {
      if (item is! Map) continue;
      final values = [
        item['id'],
        item['source_document'],
        if (item['effective_date'] != null)
          'effective ${item['effective_date']}',
        if (item['applicable_area'] != null) 'area ${item['applicable_area']}',
        if (item['verification_status'] != null)
          'verification ${item['verification_status']}',
      ].whereType<String>().where((value) => value.isNotEmpty);
      details.add(values.join(' · '));
    }
  }
  details.addAll(range.assumptions);
  details.addAll(range.availabilityReasons);
  if (range.note?.trim() case final note? when note.isNotEmpty) {
    details.add(note);
  }
  return details.join('\n');
}

String _distanceSourceLabel(String? source) => switch (source) {
  'historical_gtfs_shape' => 'historical GTFS shape',
  'osrm_driving_approximation' => 'OSRM driving approximation',
  null || '' => 'unknown',
  _ => source,
};

String _fareSavingsSummary(
  DemoRoute route,
  String passengerType,
  double selectedFare,
) {
  final regularFare = route.fareForPassenger('Regular');
  if (passengerType == 'Regular' || regularFare == null) {
    return 'Regular: ${_formatFare(regularFare)}';
  }
  final savings = regularFare - selectedFare;
  if (savings <= 0) {
    return 'Regular: ${_formatFare(regularFare)} · '
        '$passengerType: ${_formatFare(selectedFare)}';
  }
  return 'Regular: ${_formatFare(regularFare)} · '
      '$passengerType: ${_formatFare(selectedFare)} · '
      'Save ${_formatFare(savings)}';
}
