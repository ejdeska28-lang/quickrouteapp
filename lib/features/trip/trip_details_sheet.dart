import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/trip_state.dart';
import '../../data/mock_routes.dart' show RouteOption, Segment;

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
        Semantics(
          liveRegion: true,
          child: Text(
            'Route source: ${state.routeSource}',
            style: const TextStyle(
              color: Color(0xFF5C4C46),
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (state.isApiRouteLoading)
          Text(
            state.hasTransitOptions
                ? 'Checking the backend; showing available routes meanwhile.'
                : 'Checking for backend transit routes; showing the walking option meanwhile.',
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
        if (state.selectedRoute.dataSource case final source?)
          Tooltip(
            message: source,
            child: Text(
              source,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFF5C4C46), fontSize: 12),
            ),
          ),
        if (state.selectedRoute.segments.any(
          (segment) =>
              segment.transportMode != 'Walk' && segment.geometryIsApproximate,
        ))
          const Text(
            'Dashed transit lines are approximate; this GTFS route has no usable shape data.',
            style: TextStyle(color: Color(0xFF5C4C46), fontSize: 12),
          ),
        if (state.hasTransitOptions) ...[
          const SizedBox(height: 8),
          const _DataEstimateNotice(),
        ],
      ],
    ),
  );
}

class _DataEstimateNotice extends StatelessWidget {
  const _DataEstimateNotice();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF1D6),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE7C982)),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, color: Color(0xFF704B00), size: 20),
        SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Historical schedule estimates',
                style: TextStyle(
                  color: Color(0xFF503900),
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'Uses 2013–2015 GTFS, not live service or traffic. '
                'The selected time checks the schedule; times and fares may differ.',
                style: TextStyle(
                  color: Color(0xFF503900),
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          label:
              '$routeCountLabel, ${distanceKm.toStringAsFixed(1)} kilometres',
          child: Text(
            '$routeCountLabel · ${distanceKm.toStringAsFixed(1)} km',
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
          ),
        ),
        const SizedBox(height: 12),
        for (final route in state.routes)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _RouteOptionCard(
              state: state,
              route: route,
              ranking: _primaryRanking(route.tags),
            ),
          ),
      ],
    );
  }
}

String _primaryRanking(Set<String> rankings) =>
    const ['Optimal', 'Fastest', 'Cheapest'].firstWhere(
      rankings.contains,
      orElse: () => rankings.contains('Backend API') ? 'Backend API' : 'Route',
    );

class _RouteModeBar extends StatelessWidget {
  const _RouteModeBar({required this.route});

  final RouteOption route;

  @override
  Widget build(BuildContext context) {
    final segments = route.segments;
    if (segments.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final segment in segments)
                  Semantics(
                    container: true,
                    label:
                        '${segment.transportMode}, '
                        '${segment.durationAvailable ? '${segment.durationMinutes} minutes' : 'duration unavailable'}',
                    child: Container(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth,
                        minHeight: 36,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: _modeBarColor(segment.transportMode),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _transportIcon(segment.transportMode),
                            color: Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              _transportLabel(segment.transportMode),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            segment.durationAvailable
                                ? '${segment.durationMinutes}m'
                                : 'N/A',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class RouteDetailView extends StatelessWidget {
  const RouteDetailView({super.key, required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) {
    final route = state.selectedRoute;
    final ranking = _primaryRanking(route.tags);
    final selectedFare = route.fareForPassenger(state.passengerType);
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
              ? '${_routeDisplayTitle(route)}, $ranking route. '
                    '${route.totalMinutes} minutes. '
                    'Arrive ${route.arrivalTimeLabel}.'
              : '${_routeDisplayTitle(route)}, $ranking route. '
                    'Travel duration and arrival time unavailable.',
          child: Card(
            color: const Color(0xFFF8E9EB),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RouteStrategyBadge(ranking),
                  const SizedBox(height: 10),
                  Text(
                    '${_routeDisplayTitle(route)} · '
                    '${(route.distanceMeters / 1000).toStringAsFixed(1)} km',
                    style: const TextStyle(
                      color: Color(0xFF35252A),
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    route.durationAvailable
                        ? 'Leave ${route.departureTimeLabel} · '
                              '${route.totalMinutes} min · '
                              'Arrive ${route.arrivalTimeLabel}'
                        : 'Travel duration and arrival time unavailable',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    route.headwayEstimateAvailable
                        ? 'Includes about ${route.waitingMinutes} min estimated headway wait'
                        : 'Headway wait unavailable in feed; not included',
                    style: const TextStyle(
                      color: Color(0xFF5C4C46),
                      fontSize: 12,
                    ),
                  ),
                  if (route.transfers > 0)
                    const Text(
                      'Transfer time is not included in the estimate',
                      style: TextStyle(color: Color(0xFF5C4C46), fontSize: 12),
                    ),
                  const SizedBox(height: 10),
                  _RouteModeBar(route: route),
                  const SizedBox(height: 8),
                  Text(
                    '${state.passengerType} fare: ${_formatFare(selectedFare)}',
                    style: const TextStyle(
                      color: Color(0xFF5C4C46),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('Fare comparison', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        FareComparison(state: state),
        const SizedBox(height: 12),
        Text('Trip timeline', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        StepList(state: state),
      ],
    );
  }
}

class _RouteOptionCard extends StatelessWidget {
  const _RouteOptionCard({
    required this.state,
    required this.route,
    required this.ranking,
  });

  final QuickRouteState state;
  final DemoRoute route;
  final String ranking;

  @override
  Widget build(BuildContext context) {
    final selected = state.selectedRoute.id == route.id;
    final fare = _passengerFare(state, route);
    final fareLabel = _formatFare(fare);
    final durationLabel = route.durationAvailable
        ? '${route.totalMinutes} min'
        : 'Duration unavailable';
    final accessibleRankings = [
      for (final badge in const ['Optimal', 'Fastest', 'Cheapest'])
        if (route.tags.contains(badge))
          switch (badge) {
            'Optimal' => 'Optimal, recommended route',
            'Fastest' => 'Fastest route',
            _ => 'Cheapest route',
          },
      if (route.tags.contains('Backend API')) 'Backend API route',
    ].join(', ');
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
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFF8E9EB) : const Color(0xFFFFF9F0),
            borderRadius: BorderRadius.circular(16),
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
                  Expanded(
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (route.tags.contains('Backend API'))
                          const _RouteStrategyBadge('Backend API'),
                        for (final badge in const [
                          'Optimal',
                          'Fastest',
                          'Cheapest',
                        ])
                          if (route.tags.contains(badge))
                            _RouteStrategyBadge(badge),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fareLabel,
                    style: const TextStyle(
                      color: Color(0xFF35252A),
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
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
              const SizedBox(height: 8),
              _RouteModeBar(route: route),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    route.durationAvailable
                        ? 'Leave ${route.departureTimeLabel} · '
                              'Arrive ${route.arrivalTimeLabel}'
                        : 'Arrival time unavailable',
                  ),
                  Text(
                    '${route.transfers} '
                    '${route.transfers == 1 ? 'transfer' : 'transfers'}',
                  ),
                  Text(
                    route.tags.contains('Backend API')
                        ? '~${route.walkingDistance} m estimated access/egress'
                        : '${route.walkingDistance} m walking',
                  ),
                ],
              ),
              if (_differenceFromOptimal(state, route, ranking)
                  case final difference?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    difference,
                    style: const TextStyle(
                      color: Color(0xFF5C4C46),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String? _differenceFromOptimal(
    QuickRouteState state,
    DemoRoute route,
    String ranking,
  ) {
    if (!const ['Optimal', 'Fastest', 'Cheapest'].contains(ranking)) {
      return null;
    }
    if (ranking == 'Optimal') return null;
    final optimal = state.routes.firstWhere(
      (option) => option.tags.contains('Optimal'),
      orElse: () => route,
    );
    final timeDifference = optimal.totalMinutes - route.totalMinutes;
    final routeFare = _passengerFare(state, route);
    final optimalFare = _passengerFare(state, optimal);
    if (routeFare == null || optimalFare == null) {
      return 'Fare unavailable for selected passenger type';
    }
    final fareDifference = routeFare - optimalFare;
    final timeLabel = timeDifference == 0
        ? 'same time'
        : '${timeDifference.abs()} min '
              '${timeDifference > 0 ? 'faster' : 'slower'}';
    final fareLabel = fareDifference.abs() < 0.5
        ? 'same fare'
        : '₱${fareDifference.abs().toStringAsFixed(2)} '
              '${fareDifference > 0 ? 'more' : 'less'}';
    return '$timeLabel · $fareLabel vs Optimal';
  }
}

class _RouteStrategyBadge extends StatelessWidget {
  const _RouteStrategyBadge(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final icon = switch (label) {
      'Optimal' => Icons.star_outline,
      'Fastest' => Icons.bolt,
      'Backend API' => Icons.cloud_outlined,
      _ => Icons.payments_outlined,
    };
    final displayLabel = label == 'Optimal' ? 'Optimal · Recommended' : label;
    return Chip(
      avatar: Icon(icon, size: 16),
      label: Text(displayLabel),
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
    );
  }
}

class FareComparison extends StatelessWidget {
  const FareComparison({super.key, required this.state});

  final QuickRouteState state;

  static const _passengers = ['Regular', 'Student', 'Senior', 'PWD'];

  @override
  Widget build(BuildContext context) {
    final route = state.selectedRoute;
    final regular = route.fareForPassenger('Regular');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final passenger in _passengers)
              _FareCategoryCard(
                passenger: passenger,
                fare: route.fareForPassenger(passenger),
                savings: regular == null
                    ? null
                    : passenger == 'Regular'
                    ? 0
                    : route.fareForPassenger(passenger) == null
                    ? null
                    : regular - route.fareForPassenger(passenger)!,
                selected: state.passengerType == passenger,
                onTap: () => state.setPassengerType(passenger),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Per-leg breakdown',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final leg in route.legs)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: _TransportIcon(mode: leg.transportMode),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _segmentDisplayName(leg),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${leg.origin} → ${leg.destination}',
                          style: const TextStyle(
                            color: Color(0xFF887775),
                            fontSize: 13,
                          ),
                        ),
                        if (leg.fareQuote case final quote?) ...[
                          const SizedBox(height: 4),
                          Text(
                            '${quote.source}'
                            '${quote.effectiveDate == null ? '' : ' · Effective ${quote.effectiveDate}'}',
                            style: const TextStyle(
                              color: Color(0xFF5C4C46),
                              fontSize: 11,
                            ),
                          ),
                          if (quote.note case final note?)
                            Text(
                              note,
                              style: const TextStyle(
                                color: Color(0xFF77747A),
                                fontSize: 11,
                              ),
                            ),
                        ],
                        if (!leg.fareAvailable && leg.fareQuote == null)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text(
                              'Fare unavailable for this leg.',
                              style: TextStyle(
                                color: Color(0xFF77747A),
                                fontSize: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    leg.transportMode == 'Walk'
                        ? 'Free'
                        : _formatFare(
                            leg.fareForPassenger(state.passengerType),
                          ),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _FareCategoryCard extends StatelessWidget {
  const _FareCategoryCard({
    required this.passenger,
    required this.fare,
    required this.savings,
    required this.selected,
    required this.onTap,
  });

  final String passenger;
  final double? fare;
  final double? savings;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final savings = this.savings;
    return SizedBox(
      width: 152,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFF8E9EB) : const Color(0xFFFFF9F0),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? const Color(0xFF7A1226)
                  : const Color(0xFFDDCBB7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                passenger,
                style: const TextStyle(
                  color: Color(0xFF35252A),
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _formatFare(fare),
                style: const TextStyle(
                  color: Color(0xFF35252A),
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                savings == null
                    ? 'Discount unavailable'
                    : savings == 0
                    ? 'Standard fare'
                    : 'Mode-specific · Save ₱${savings.toStringAsFixed(2)}',
                style: const TextStyle(
                  color: Color(0xFF887775),
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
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
                ? route.originPlace?.name ?? segments[index].startName
                : segments[index - 1].endName,
            segment: segments[index],
            selected: state.selectedLegIndex == index,
            onTap: () => state.selectLeg(index),
          ),
        ],
        _TimelineDestination(
          placeName: route.destinationPlace?.name ?? segments.last.endName,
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
            'Transfer at $stopName · time not included',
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

  String get _line1 => _isWalking ? '' : _segmentDisplayName(segment);

  String get _line2 {
    final duration = segment.durationAvailable
        ? '${segment.durationMinutes} min'
        : 'Duration unavailable';
    if (_isWalking) {
      return 'Walk ${segment.distanceMeters} m · '
          '$duration';
    }
    final stopCount = segment.stopCount;
    final stopLabel = stopCount == 1 ? 'stop' : 'stops';
    return 'Ride $stopCount $stopLabel · $duration · '
        '${_formatFare(segment.fareForPassenger(state.passengerType))}';
  }

  String get _line3 => _isWalking ? '' : 'Get off at ${segment.endName}';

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
                  segment.transportMode == 'Walk'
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

class _TransportIcon extends StatelessWidget {
  const _TransportIcon({required this.mode});

  final String mode;

  @override
  Widget build(BuildContext context) => Icon(_transportIcon(mode), size: 20);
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
  return transitLegs
      .map((segment) => _segmentDisplayName(segment, separator: ' '))
      .join(' + ');
}

String _segmentDisplayName(Segment segment, {String separator = ' · '}) {
  final mode = _transportLabel(segment.transportMode);
  final routeName = segment.routeName.trim();
  if (mode == 'Walk' ||
      routeName.isEmpty ||
      _routeNameKey(routeName) == _routeNameKey(mode)) {
    return mode;
  }
  return '$mode$separator$routeName';
}

String _routeNameKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

IconData _transportIcon(String mode) => switch (mode) {
  'Walk' => Icons.directions_walk,
  'Jeepney' || 'Traditional jeepney' => Icons.directions_bus,
  'City bus (PUB)' => Icons.directions_bus_filled,
  _ => Icons.train,
};

DemoRoute? _routeUsingMode(QuickRouteState state, String mode) {
  for (final route in state.modeRoutes) {
    if (route.legs.any((leg) => leg.transportMode == mode)) return route;
  }
  return null;
}

String _modeSegmentSummary(List<TransportLeg> legs) =>
    legs.map((leg) => '${leg.origin} → ${leg.destination}').join(' · ');

Color _modeBarColor(String mode) => switch (mode) {
  'LRT-1' => const Color(0xFF7A1226),
  'Jeepney' => const Color(0xFF1F5A7A),
  'E-jeep' => const Color(0xFF8A5700),
  'City bus (PUB)' => const Color(0xFF3D6B45),
  _ => const Color(0xFF963F4C),
};

double? _passengerFare(QuickRouteState state, DemoRoute route) =>
    route.fareForPassenger(state.passengerType);

String _formatFare(double? value) =>
    value == null ? 'Fare unavailable' : '₱${value.toStringAsFixed(2)}';
