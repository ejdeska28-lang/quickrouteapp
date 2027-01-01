import 'package:flutter/material.dart';

import '../core/responsive_layout.dart';
import '../core/app_config.dart';
import '../core/trip_state.dart';

class RouteResultsScreen extends StatefulWidget {
  const RouteResultsScreen({
    super.key,
    required this.origin,
    required this.destination,
  });

  final String origin;
  final String destination;

  @override
  State<RouteResultsScreen> createState() => _RouteResultsScreenState();
}

class _RouteResultsScreenState extends State<RouteResultsScreen> {
  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Route options')),
        body: MaxWidth(
          maxWidth: 720,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _LocationPair(
                origin: widget.origin,
                destination: widget.destination,
              ),
              const SizedBox(height: 16),
              for (var i = 0; i < state.routes.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    onTap: () => state.selectRoute(state.routes[i]),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: state.selectedRoute.id == state.routes[i].id
                            ? const Color(0xFFF8E9EB)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: state.selectedRoute.id == state.routes[i].id
                              ? const Color(0xFF963F4C)
                              : const Color(0xFFE9E5E5),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.routes[i].label,
                            style: const TextStyle(
                              color: Color(0xFF963F4C),
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  state.routes[i].title,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              Text(
                                state.routes[i].durationAvailable
                                    ? '${state.routes[i].estimatedMinutes} min'
                                    : 'Duration unavailable',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(state.routes[i].summary),
                          Text(
                            '${state.routes[i].fareForPassenger(state.passengerType) == null ? 'Fare unavailable' : '₱${state.routes[i].fareForPassenger(state.passengerType)!.toStringAsFixed(2)}'} • ${state.routes[i].transfers == 1 ? '1 transfer' : '${state.routes[i].transfers} transfers'} • ${state.routes[i].walkingDistance} m walk',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              FilledButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => FareComparisonScreen(
                      origin: widget.origin,
                      destination: widget.destination,
                      route: state.selectedRoute,
                    ),
                  ),
                ),
                child: const Text('Compare fares'),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => RouteDetailsScreen(
                      origin: widget.origin,
                      destination: widget.destination,
                      route: state.selectedRoute,
                    ),
                  ),
                ),
                child: const Text('Start this route'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FareComparisonScreen extends StatefulWidget {
  const FareComparisonScreen({
    super.key,
    required this.origin,
    required this.destination,
    required this.route,
  });

  final String origin;
  final String destination;
  final DemoRoute route;

  @override
  State<FareComparisonScreen> createState() => _FareComparisonScreenState();
}

class _FareComparisonScreenState extends State<FareComparisonScreen> {
  String _passengerType = 'Regular';

  @override
  Widget build(BuildContext context) {
    final regular = widget.route.fareForPassenger('Regular');
    return Scaffold(
      appBar: AppBar(title: const Text('Fare comparison')),
      body: MaxWidth(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${widget.origin} → ${widget.destination}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final passenger in [
                    'Regular',
                    'Student',
                    'Senior',
                    'PWD',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(passenger),
                        selected: _passengerType == passenger,
                        selectedColor: const Color(0xFF7A1F35),
                        labelStyle: TextStyle(
                          color: _passengerType == passenger
                              ? Colors.white
                              : const Color(0xFF35252A),
                          fontWeight: FontWeight.w800,
                        ),
                        onSelected: (_) {
                          setState(() => _passengerType = passenger);
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _fareCard(
              context,
              'Regular',
              regular,
              regular,
              _passengerType == 'Regular',
            ),
            _fareCard(
              context,
              'Student',
              widget.route.fareForPassenger('Student'),
              regular,
              _passengerType == 'Student',
            ),
            _fareCard(
              context,
              'Senior',
              widget.route.fareForPassenger('Senior'),
              regular,
              _passengerType == 'Senior',
            ),
            _fareCard(
              context,
              'PWD',
              widget.route.fareForPassenger('PWD'),
              regular,
              _passengerType == 'PWD',
            ),
            const SizedBox(height: 10),
            Text(
              'Per-leg fare breakdown',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final leg in widget.route.legs)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: _LegIcon(leg.transportMode),
                  title: Text(leg.transportMode),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        leg.transportMode == 'Walk'
                            ? '${leg.walkingDistance ?? widget.route.walkingDistance} m walking'
                            : '${leg.origin} → ${leg.destination}',
                      ),
                      if (leg.fareQuote case final quote?)
                        Text(
                          '${quote.source}'
                          '${quote.effectiveDate == null ? '' : ' · Effective ${quote.effectiveDate}'}'
                          '${quote.note == null ? '' : ' · ${quote.note}'}',
                          style: const TextStyle(fontSize: 11),
                        ),
                    ],
                  ),
                  trailing: Text(
                    leg.transportMode == 'Walk'
                        ? 'Free'
                        : leg.fareForPassenger(_passengerType) == null
                        ? 'Fare unavailable'
                        : '₱${leg.fareForPassenger(_passengerType)!.toStringAsFixed(2)}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            Card(
              color: const Color(0xFFF8E9EB),
              child: ListTile(
                title: const Text(
                  'Total estimated fare',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                trailing: Text(
                  regular == null
                      ? 'Fare unavailable'
                      : '₱${regular.toStringAsFixed(2)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Historic transit routes and all fares are estimates.',
              style: TextStyle(
                color: Color(0xFF887775),
                fontWeight: FontWeight.w800,
              ),
            ),
            const Text(
              'Feed: Sakay.ph / DOTC GTFS (2013–2015). Fare sources and '
              'effective dates are shown per leg; verify current fares with operators.',
              style: TextStyle(color: Color(0xFF887775)),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => RouteDetailsScreen(
                    origin: widget.origin,
                    destination: widget.destination,
                    route: widget.route,
                  ),
                ),
              ),
              child: const Text('Start this route'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fareCard(
    BuildContext context,
    String label,
    double? fare,
    double? regularFare,
    bool selected,
  ) {
    final savings = fare == null || regularFare == null
        ? null
        : regularFare - fare;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: selected ? const Color(0xFFF8E9EB) : const Color(0xFFFFF9F0),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? const Color(0xFF963F4C) : const Color(0xFFDDCBB7),
          width: selected ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  if (label != 'Regular') ...[
                    const SizedBox(height: 4),
                    Text(
                      savings == null
                          ? 'Discount unavailable'
                          : savings == 0
                          ? 'Standard fare'
                          : 'Mode-specific discount • Save ₱${savings.toStringAsFixed(2)}',
                      style: const TextStyle(
                        color: Color(0xFF52785D),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Text(
              fare == null ? 'Fare unavailable' : '₱${fare.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ],
        ),
      ),
    );
  }
}

class RouteDetailsScreen extends StatelessWidget {
  const RouteDetailsScreen({
    super.key,
    required this.origin,
    required this.destination,
    required this.route,
  });

  final String origin;
  final String destination;
  final DemoRoute route;

  @override
  Widget build(BuildContext context) {
    final regularFare = route.fareForPassenger('Regular');
    return Scaffold(
      appBar: AppBar(title: const Text('Paano pumunta')),
      body: MaxWidth(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Journey Steps',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Card(
              color: const Color(0xFFF8E9EB),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: _SummaryMetric(
                        label: 'Duration',
                        value: route.durationAvailable
                            ? '${route.estimatedMinutes} min'
                            : 'Unavailable',
                      ),
                    ),
                    Expanded(
                      child: _SummaryMetric(
                        label: 'Transfers',
                        value: '${route.transfers}',
                      ),
                    ),
                    Expanded(
                      child: _SummaryMetric(
                        label: 'Fare',
                        value: regularFare == null
                            ? 'Unavailable'
                            : '₱${regularFare.toStringAsFixed(2)}',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < route.legs.length; i++) ...[
              _JourneyLegCard(index: i + 1, leg: route.legs[i], route: route),
            ],
            const SizedBox(height: 8),
            Text('Destination', style: Theme.of(context).textTheme.labelLarge),
            Text(destination, style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
    );
  }
}

class _LocationPair extends StatelessWidget {
  const _LocationPair({required this.origin, required this.destination});

  final String origin;
  final String destination;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 14,
                backgroundColor: Color(0xFF7A1F35),
                foregroundColor: Colors.white,
                child: Text('A', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'From',
                      style: TextStyle(
                        color: Color(0xFF887775),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      origin,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              const CircleAvatar(
                radius: 14,
                backgroundColor: Color(0xFFA9233D),
                foregroundColor: Colors.white,
                child: Text('B', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'To',
                      style: TextStyle(
                        color: Color(0xFF887775),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      destination,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          color: Color(0xFF887775),
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        style: const TextStyle(
          color: Color(0xFF35252A),
          fontWeight: FontWeight.w900,
        ),
      ),
    ],
  );
}

class _JourneyLegCard extends StatelessWidget {
  const _JourneyLegCard({
    required this.index,
    required this.leg,
    required this.route,
  });

  final int index;
  final TransportLeg leg;
  final DemoRoute route;

  @override
  Widget build(BuildContext context) {
    final isWalk = leg.transportMode == 'Walk';
    final fare = leg.fareForPassenger('Regular');
    final fareLabel = isWalk
        ? 'Free'
        : fare == null
        ? 'Fare unavailable'
        : '₱${fare.toStringAsFixed(2)} fare';
    final durationLabel = leg.durationAvailable
        ? '${leg.estimatedMinutes} min'
        : 'Duration unavailable';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: isWalk
                      ? const Color(0xFFEDE0CE)
                      : const Color(0xFF7A1F35),
                  foregroundColor: isWalk
                      ? const Color(0xFF7A1F35)
                      : Colors.white,
                  child: _LegIcon(leg.transportMode),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    leg.transportMode == 'Walk'
                        ? 'Walk to ${leg.destination}'
                        : '${leg.transportMode} • ${leg.origin} to ${leg.destination}',
                    style: const TextStyle(
                      color: Color(0xFF35252A),
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Map view for leg $index is ready.'),
                      ),
                    );
                  },
                  child: const Text('Map'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              leg.direction,
              style: const TextStyle(
                color: Color(0xFF887775),
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isWalk
                  ? '${leg.walkingDistance ?? route.walkingDistance} m${leg.durationAvailable ? ' • ${leg.estimatedMinutes} min' : ''}'
                  : 'Board at ${leg.origin} • Drop off at ${leg.destination} • ${leg.stops ?? 0} stops',
            ),
            const SizedBox(height: 4),
            Text(
              '$durationLabel • $fareLabel',
              style: const TextStyle(
                color: Color(0xFF52785D),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegIcon extends StatelessWidget {
  const _LegIcon(this.mode);

  final String mode;

  @override
  Widget build(BuildContext context) => Icon(switch (mode) {
    'Walk' => Icons.directions_walk,
    'Jeepney' => Icons.directions_bus,
    'E-Jeep' => Icons.electric_rickshaw,
    'Bus' => Icons.directions_bus_filled,
    _ => Icons.train,
  }, size: 20);
}

class AlternativeModesScreen extends StatefulWidget {
  const AlternativeModesScreen({super.key});

  @override
  State<AlternativeModesScreen> createState() => _AlternativeModesScreenState();
}

class _AlternativeModesScreenState extends State<AlternativeModesScreen> {
  int _selected = 0;

  @override
  Widget build(BuildContext context) {
    const modes = [
      (icon: Icons.train, title: 'LRT', minutes: 28, fare: 26.0),
      (icon: Icons.directions_bus, title: 'Jeepney', minutes: 39, fare: 18.0),
      (icon: Icons.electric_rickshaw, title: 'E-Jeep', minutes: 32, fare: 22.0),
      (
        icon: Icons.directions_bus_filled,
        title: 'Bus',
        minutes: 36,
        fare: 20.0,
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Alternative modes')),
      body: MaxWidth(
        maxWidth: 720,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Choose a travel option',
              style: TextStyle(
                color: Color(0xFF35252A),
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < modes.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  onTap: () => setState(() => _selected = i),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: i == _selected
                          ? const Color(0xFFF8E9EB)
                          : const Color(0xFFFFF9F0),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: i == _selected
                            ? const Color(0xFF963F4C)
                            : const Color(0xFFDDCBB7),
                        width: i == _selected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: i == _selected
                              ? const Color(0xFF7A1F35)
                              : const Color(0xFFEDE0CE),
                          foregroundColor: i == _selected
                              ? Colors.white
                              : const Color(0xFF7A1F35),
                          child: Icon(modes[i].icon),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                modes[i].title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF35252A),
                                ),
                              ),
                              Text(
                                i == _selected ? 'Recommended' : 'Available',
                                style: const TextStyle(
                                  color: Color(0xFF887775),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${modes[i].minutes} min',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF35252A),
                              ),
                            ),
                            Text(
                              '₱${modes[i].fare.toStringAsFixed(0)}',
                              style: const TextStyle(
                                color: Color(0xFF7A1F35),
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ResponsiveTripSummary extends StatelessWidget {
  const ResponsiveTripSummary({
    super.key,
    required this.origin,
    required this.destination,
    required this.compact,
    required this.onStartNavigation,
  });

  final String origin;
  final String destination;
  final bool compact;
  final VoidCallback onStartNavigation;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: EdgeInsets.all(compact ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$origin → $destination',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: onStartNavigation,
            child: const Text('Start navigation'),
          ),
        ],
      ),
    ),
  );
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, this.onPlanTrip, this.onViewTrip});

  final VoidCallback? onPlanTrip;
  final VoidCallback? onViewTrip;

  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(title: const Text('Account')),
          body: MaxWidth(
            maxWidth: 1040,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Card(
                    color: const Color(AppConfig.navActiveColor),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppConfig.radiusMedium,
                      ),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(12),
                      leading: const CircleAvatar(
                        radius: 28,
                        backgroundColor: Color(AppConfig.primaryColor),
                        foregroundColor: Colors.white,
                        child: Text(
                          'QR',
                          style: TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      title: const Text(
                        'QuickRoute commuter',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Text(state.passengerType),
                    ),
                  ),
                ),
                const TabBar(
                  isScrollable: true,
                  tabs: [
                    Tab(text: 'Overview'),
                    Tab(text: 'Saved places'),
                    Tab(text: 'Saved trips'),
                    Tab(text: 'Trip history'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _AccountOverview(state: state),
                      _SavedPlacesTab(state: state, onPlanTrip: onPlanTrip),
                      _SavedTripsTab(
                        state: state,
                        onPlanTrip: onPlanTrip,
                        onViewTrip: onViewTrip,
                      ),
                      _TripHistoryTab(state: state, onViewTrip: onViewTrip),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountOverview extends StatelessWidget {
  const _AccountOverview({required this.state});

  final QuickRouteState state;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final preferences = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Passenger classification',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final value in ['Regular', 'Student', 'Senior', 'PWD'])
                ChoiceChip(
                  label: Text(value),
                  selected: state.passengerType == value,
                  selectedColor: const Color(0xFFF8E9EB),
                  onSelected: (_) => state.setPassengerType(value),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _AccountMetric(
                label: 'Saved places',
                value: '${state.savedPlaces.length}',
                icon: Icons.bookmark_outline,
              ),
              _AccountMetric(
                label: 'Recent places',
                value: '${state.recentPlaces.length}',
                icon: Icons.place_outlined,
              ),
              _AccountMetric(
                label: 'Saved trips',
                value: '${state.savedRoutes.length}',
                icon: Icons.bookmark_outline,
              ),
              _AccountMetric(
                label: 'Trips',
                value: '${state.tripHistory.length}',
                icon: Icons.route_outlined,
              ),
            ],
          ),
        ],
      );
      final shortcuts = Column(
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.bookmark_outline),
              title: const Text('Saved places'),
              subtitle: Text(
                '${state.savedPlaces.length} places stored locally',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DefaultTabController.of(context).animateTo(1),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              leading: const Icon(Icons.bookmark_added_outlined),
              title: const Text('Saved trips'),
              subtitle: Text('${state.savedRoutes.length} trips saved'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DefaultTabController.of(context).animateTo(2),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Trip history'),
              subtitle: Text('${state.tripHistory.length} planned trips'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => DefaultTabController.of(context).animateTo(3),
            ),
          ),
          const Card(
            margin: EdgeInsets.only(top: 8),
            child: ListTile(
              leading: Icon(Icons.phone_android),
              title: Text('Prototype profile'),
              subtitle: Text(
                'Preferences and saved places are stored on this device.',
              ),
            ),
          ),
        ],
      );
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (constraints.maxWidth >= 760)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: preferences),
                const SizedBox(width: 20),
                Expanded(child: shortcuts),
              ],
            )
          else ...[
            preferences,
            const SizedBox(height: 16),
            shortcuts,
          ],
        ],
      );
    },
  );
}

class _AccountMetric extends StatelessWidget {
  const _AccountMetric({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 104),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(AppConfig.navActiveColor),
      borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
      border: Border.all(color: const Color(AppConfig.borderColor)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: const Color(AppConfig.primaryColor)),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Color(0xFF252326),
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              label,
              style: const TextStyle(color: Color(0xFF77747A), fontSize: 11),
            ),
          ],
        ),
      ],
    ),
  );
}

class _SavedPlacesTab extends StatelessWidget {
  const _SavedPlacesTab({required this.state, required this.onPlanTrip});

  final QuickRouteState state;
  final VoidCallback? onPlanTrip;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text(
        'Use saved or recently searched places in your next trip.',
        style: TextStyle(color: Color(0xFF77747A)),
      ),
      const SizedBox(height: 10),
      const _SettingsSectionTitle('Saved places'),
      if (state.savedPlaces.isEmpty)
        const Card(
          child: ListTile(
            leading: Icon(Icons.bookmark_border),
            title: Text('No saved places yet'),
            subtitle: Text('Save a place from Search to find it here.'),
          ),
        )
      else
        for (final place in state.savedPlaces)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(
                Icons.place_outlined,
                color: Color(0xFF963F4C),
              ),
              title: Text(place.name),
              subtitle: Text('${place.area} · ${place.type.name}'),
              trailing: IconButton(
                tooltip: 'Remove saved place',
                onPressed: () => state.toggleSavedPlace(place),
                icon: const Icon(Icons.bookmark_remove_outlined),
              ),
              onTap: () {
                state.setOriginPlace(place);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('${place.name} set as starting point'),
                  ),
                );
                onPlanTrip?.call();
              },
            ),
          ),
      const SizedBox(height: 12),
      const _SettingsSectionTitle('Recent places'),
      if (state.recentPlaces.isEmpty)
        const Card(
          child: ListTile(
            leading: Icon(Icons.history),
            title: Text('No recent places yet'),
            subtitle: Text('Places selected from Search will appear here.'),
          ),
        )
      else
        for (final place in state.recentPlaces)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: const Icon(Icons.history, color: Color(0xFF963F4C)),
              title: Text(place.name),
              subtitle: Text('${place.area} · ${place.type.name}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                state.setOriginPlace(place);
                onPlanTrip?.call();
              },
            ),
          ),
    ],
  );
}

class _SavedTripsTab extends StatelessWidget {
  const _SavedTripsTab({
    required this.state,
    required this.onPlanTrip,
    required this.onViewTrip,
  });

  final QuickRouteState state;
  final VoidCallback? onPlanTrip;
  final VoidCallback? onViewTrip;

  @override
  Widget build(BuildContext context) {
    if (state.savedRoutes.isEmpty) {
      return ListView(
        padding: EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: Icon(Icons.bookmark_border),
              title: Text('No saved trips yet'),
              subtitle: Text('Save a trip from Trip Details to find it here.'),
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final route in state.savedRoutes)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
              side: const BorderSide(color: Color(AppConfig.borderColor)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    route.title.isEmpty
                        ? _routeFallbackTitle(route)
                        : route.title,
                    style: const TextStyle(
                      color: Color(AppConfig.darkTextColor),
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${route.originPlace?.name ?? 'Starting point'} → '
                    '${route.destinationPlace?.name ?? 'Destination'}',
                    style: const TextStyle(
                      color: Color(AppConfig.mutedTextColor),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      Text(
                        '${route.totalMinutes} min',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        _savedRouteFareLabel(state, route),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        _routeModes(route),
                        style: const TextStyle(
                          color: Color(AppConfig.mutedTextColor),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _savedDateLabel(state.savedAtForRoute(route)),
                    style: const TextStyle(
                      color: Color(AppConfig.mutedTextColor),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final openButton = OutlinedButton.icon(
                        onPressed: () {
                          if (state.openSavedRoute(route)) {
                            onViewTrip?.call();
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'This saved trip is incomplete and cannot be opened.',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.visibility_outlined),
                        label: const Text('Open'),
                      );
                      final planButton = FilledButton.icon(
                        onPressed: () {
                          if (state.planSavedRoute(route)) {
                            onPlanTrip?.call();
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'This saved trip is incomplete and cannot be planned again.',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.route_outlined),
                        label: const Text('Plan again'),
                      );
                      final removeButton = IconButton(
                        tooltip: 'Remove saved trip',
                        onPressed: () => state.toggleSavedRoute(route),
                        icon: const Icon(Icons.bookmark_remove_outlined),
                      );
                      if (constraints.maxWidth < 320) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            openButton,
                            const SizedBox(height: 8),
                            planButton,
                            Align(
                              alignment: Alignment.centerRight,
                              child: removeButton,
                            ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: openButton),
                          const SizedBox(width: 8),
                          Expanded(child: planButton),
                          removeButton,
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String _routeFallbackTitle(DemoRoute route) => route.legs
    .where((leg) => leg.transportMode != 'Walk')
    .map((leg) => leg.transportMode)
    .toSet()
    .join(' + ');

String _routeModes(DemoRoute route) => route.legs
    .where((leg) => leg.transportMode != 'Walk')
    .map((leg) => leg.transportMode)
    .toSet()
    .join(' · ');

String _savedRouteFareLabel(QuickRouteState state, DemoRoute route) {
  final range =
      route.fareRangeForPassenger(state.passengerType) ?? route.fareRange;
  if (range != null && range.hasAmountRange) {
    if (range.status == 'available' && range.minimum == range.maximum) {
      final fare = route.fareForPassenger(state.passengerType);
      return fare == null ? '₱Unavailable' : '₱${fare.toStringAsFixed(2)}';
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
    return '$estimateLabel · $passenger '
        '$currency${range.minimum!.toStringAsFixed(2)}–'
        '$currency${range.maximum!.toStringAsFixed(2)}';
  }
  final fare = route.fareForPassenger(state.passengerType);
  return fare == null ? '₱Unavailable' : '₱${fare.toStringAsFixed(2)}';
}

String _savedDateLabel(DateTime? savedAt) {
  if (savedAt == null) return 'Saved date unavailable';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = savedAt.hour % 12 == 0 ? 12 : savedAt.hour % 12;
  final minute = savedAt.minute.toString().padLeft(2, '0');
  final period = savedAt.hour >= 12 ? 'PM' : 'AM';
  return 'Saved ${months[savedAt.month - 1]} ${savedAt.day}, '
      '${savedAt.year} · $hour:$minute $period';
}

class _TripHistoryTab extends StatelessWidget {
  const _TripHistoryTab({required this.state, required this.onViewTrip});

  final QuickRouteState state;
  final VoidCallback? onViewTrip;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      if (state.tripHistory.isEmpty)
        const Card(
          child: ListTile(
            leading: Icon(Icons.route_outlined),
            title: Text('No trips yet'),
            subtitle: Text(
              'Trips started from a route preview will appear here.',
            ),
          ),
        )
      else
        for (final item in state.tripHistory)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                item.completed ? Icons.check_circle_outline : Icons.navigation,
                color: const Color(0xFF963F4C),
              ),
              title: Text(
                '${item.route.originPlace?.name ?? 'Starting point'} → '
                '${item.route.destinationPlace?.name ?? 'Destination'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${item.route.summary}${item.route.durationAvailable ? ' · ${item.route.estimatedMinutes} min' : ' · Duration unavailable'} · '
                '${item.completed ? 'Completed' : 'In progress'}',
              ),
              trailing: Text(
                item.route.fareForPassenger(state.passengerType) == null
                    ? 'Fare unavailable'
                    : '₱${item.route.fareForPassenger(state.passengerType)!.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
              onTap:
                  item.route.originPlace == null ||
                      item.route.destinationPlace == null
                  ? null
                  : () {
                      state
                        ..setOriginPlace(item.route.originPlace!)
                        ..setDestinationPlace(item.route.destinationPlace!);
                      onViewTrip?.call();
                    },
            ),
          ),
    ],
  );
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: MaxWidth(
          maxWidth: 720,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _SettingsSectionTitle('Passenger type'),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final value in ['Regular', 'Student', 'Senior', 'PWD'])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(value),
                          selected: state.passengerType == value,
                          showCheckmark: true,
                          checkmarkColor: Colors.white,
                          selectedColor: const Color(AppConfig.primaryColor),
                          labelStyle: TextStyle(
                            color: state.passengerType == value
                                ? Colors.white
                                : const Color(0xFF35252A),
                            fontWeight: FontWeight.w800,
                          ),
                          onSelected: (_) => state.setPassengerType(value),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const _SettingsSectionTitle('Preferred transport modes'),
              const Text(
                'Preferences help rank routes; they do not enable unavailable services.',
                style: TextStyle(color: Color(0xFF77747A), fontSize: 13),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final mode in [
                    'LRT-1',
                    'LRT-2',
                    'Jeepney',
                    'City bus (PUB)',
                  ])
                    FilterChip(
                      label: Text(mode),
                      selected: state.preferredTransportModes.contains(mode),
                      selectedColor: const Color(0xFFF8E9EB),
                      onSelected: (selected) async {
                        final preferences = Set<String>.from(
                          state.preferredTransportModes,
                        );
                        if (selected) {
                          preferences.add(mode);
                        } else {
                          preferences.remove(mode);
                        }
                        await state.setPreferredTransports(preferences);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const _SettingsSectionTitle('Maximum walking distance'),
              Slider(
                value: state.maximumWalkingDistance.clamp(100, 1000),
                min: 100,
                max: 1000,
                divisions: 9,
                label: '${state.maximumWalkingDistance.round()} m',
                activeColor: const Color(AppConfig.primaryColor),
                onChanged: state.setMaximumWalkingDistance,
              ),
              Row(
                children: [
                  const Text(
                    '100 m',
                    style: TextStyle(color: Color(0xFF77747A), fontSize: 13),
                  ),
                  const Spacer(),
                  Text(
                    '${state.maximumWalkingDistance.round()} m',
                    style: const TextStyle(
                      color: Color(AppConfig.primaryColor),
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const Spacer(),
                  const Text(
                    '1 km',
                    style: TextStyle(color: Color(0xFF77747A), fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                tileColor: const Color(0xFFFFF9F0),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                  side: const BorderSide(color: Color(0xFFDDCBB7)),
                ),
                title: const Text('Simple Map'),
                subtitle: const Text('Hide map labels and keep route markers'),
                value: state.simpleMap,
                onChanged: state.setSimpleMap,
              ),
              const SizedBox(height: 16),
              const _SettingsSectionTitle('Accessibility'),
              DropdownButtonFormField<String>(
                initialValue: state.textSize,
                decoration: const InputDecoration(
                  labelText: 'Text size',
                  helperText: 'System follows your device setting.',
                ),
                items: const [
                  DropdownMenuItem(value: 'System', child: Text('System')),
                  DropdownMenuItem(value: '100%', child: Text('100%')),
                  DropdownMenuItem(value: '115%', child: Text('115%')),
                  DropdownMenuItem(value: '130%', child: Text('130%')),
                  DropdownMenuItem(value: '150%', child: Text('150%')),
                ],
                onChanged: (value) {
                  if (value != null) state.setTextSize(value);
                },
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                title: const Text('High contrast'),
                subtitle: const Text('Strengthen borders and map pins'),
                value: state.highContrast,
                onChanged: state.setHighContrast,
              ),
              SwitchListTile(
                title: const Text('Reduce motion'),
                subtitle: const Text('Reduce map and sheet transitions'),
                value: state.reduceMotion,
                onChanged: state.setReduceMotion,
              ),
              SwitchListTile(
                title: const Text('Large touch targets'),
                subtitle: const Text('Use 56 dp targets'),
                value: state.largeTouchTargets,
                onChanged: state.setLargeTouchTargets,
              ),
              SwitchListTile(
                title: const Text('Colour-blind-safe routes'),
                subtitle: const Text('Use distinct route line patterns'),
                value: state.colourBlindSafeRoutes,
                onChanged: state.setColourBlindSafeRoutes,
              ),
              SwitchListTile(
                title: const Text('Step-free routes'),
                subtitle: const Text(
                  'Prototype preference only; elevator and footbridge availability is not verified.',
                ),
                value: state.stepFreeRoutes,
                onChanged: state.setStepFreeRoutes,
              ),
              const SizedBox(height: 8),
              const Text(
                'Navigation alerts',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              const Text(
                'Voice and vibration alerts are not implemented yet.',
                style: TextStyle(color: Color(0xFF77747A), fontSize: 13),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final alert in ['Voice', 'Vibration', 'Both'])
                    ChoiceChip(
                      label: Text(alert),
                      selected: state.navigationAlerts == alert,
                      onSelected: null,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                tileColor: const Color(0xFFFFF9F0),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppConfig.radiusMedium),
                  side: const BorderSide(color: Color(0xFFDDCBB7)),
                ),
                title: const Text('Journey notifications'),
                value: state.journeyNotifications,
                onChanged: state.setJourneyNotifications,
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: Icon(Icons.help_outline),
                  title: Text('Help and feedback'),
                  trailing: Icon(Icons.chevron_right),
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('QuickRoute help'),
                      content: const Text(
                        'This prototype uses local sample places and estimated routes. '
                        'Confirm fares, stops, and service with transport operators.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const Card(
                margin: EdgeInsets.only(top: 8),
                child: ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('About QuickRoute'),
                  subtitle: Text('Frontend prototype • Version 1.0.0'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionTitle extends StatelessWidget {
  const _SettingsSectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      title,
      style: const TextStyle(
        color: Color(0xFF35252A),
        fontSize: 15,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}
