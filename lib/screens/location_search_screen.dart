import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../core/app_config.dart';
import '../core/map_config.dart';
import '../core/responsive_layout.dart';
import '../core/trip_state.dart';
import '../data/mock_places.dart';
import '../data/nominatim_place_repository.dart';
import '../data/place_repository.dart';
import '../services/current_location_service.dart';

class LocationSearchScreen extends StatefulWidget {
  const LocationSearchScreen({
    super.key,
    required this.isOrigin,
    this.repository,
    this.mapController,
    this.mapReady,
    this.mapCenter,
    this.pinMode,
  });

  final bool isOrigin;
  final PlaceRepository? repository;
  final MapController? mapController;
  final ValueListenable<bool>? mapReady;
  final ValueListenable<LatLng>? mapCenter;
  final ValueNotifier<bool>? pinMode;

  @override
  State<LocationSearchScreen> createState() => _LocationSearchScreenState();
}

class _LocationSearchScreenState extends State<LocationSearchScreen> {
  static final Map<String, Place> _savedPlaces = {};
  static final List<Place> _recentPlaces = [];
  static bool _savedPlacesInitialized = false;

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  late final PlaceRepository _repository;
  int _searchRevision = 0;
  List<Place> _results = [];
  PlaceFilter _filter = PlaceFilter.all;
  String? _error;
  bool _loading = false;
  bool _showPinScreen = false;
  LatLng? _userLocation;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? defaultPlaceRepository;
    if (!_savedPlacesInitialized) {
      for (final place in _repository.getSavedPlaces()) {
        _savedPlaces[place.id] = place;
      }
      _savedPlacesInitialized = true;
    }
    if (_recentPlaces.isEmpty) {
      _recentPlaces.addAll(_repository.getRecentPlaces());
    }
    _controller.addListener(_scheduleSearch);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    final requestRevision = ++_searchRevision;
    final query = _controller.text.trim();
    if (query.isEmpty) {
      setState(() {
        _results = [];
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _results = [];
      _error = null;
      _loading = true;
    });
    _debounce = Timer(_repository.debounceDuration, () {
      _loadMatches(query, requestRevision: requestRevision);
    });
  }

  Future<void> _loadMatches(String query, {int? requestRevision}) async {
    final activeRevision = requestRevision ?? ++_searchRevision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final matches = await _repository.search(query, filter: _filter);
      if (!mounted ||
          activeRevision != _searchRevision ||
          query != _controller.text.trim()) {
        return;
      }
      setState(() {
        _results = matches;
        _loading = false;
      });
    } catch (error) {
      if (!mounted ||
          activeRevision != _searchRevision ||
          query != _controller.text.trim()) {
        return;
      }
      setState(() {
        _error = 'Place search is unavailable: $error';
        _loading = false;
      });
    }
  }

  void _select(Place place) {
    _recentPlaces.removeWhere((item) => item.id == place.id);
    _recentPlaces.insert(0, place);
    Navigator.of(context).pop(place);
  }

  void _chooseOnMap() {
    final mapController = widget.mapController;
    final mapReady = widget.mapReady;
    final mapCenter = widget.mapCenter;
    final pinMode = widget.pinMode;
    if (mapController == null ||
        mapReady == null ||
        mapCenter == null ||
        pinMode == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The shared map is not available yet.')),
      );
      return;
    }
    pinMode.value = true;
    setState(() => _showPinScreen = true);
  }

  Future<void> _useMyLocation() async {
    try {
      final location = await const GeolocatorCurrentLocationService()
          .getCurrentLocation();
      if (!mounted) return;
      setState(() => _userLocation = location);
      _select(_placeAt(location, name: 'Current location'));
    } on CurrentLocationFailure catch (failure) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_locationMessage(failure.reason))));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchRevision++;
    _controller
      ..removeListener(_scheduleSearch)
      ..dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_showPinScreen) {
      return PlaceMapPinScreen(
        mapController: widget.mapController!,
        mapReady: widget.mapReady!,
        mapCenter: widget.mapCenter!,
        onCancel: () {
          widget.pinMode?.value = false;
          setState(() => _showPinScreen = false);
        },
        onConfirm: (place) {
          widget.pinMode?.value = false;
          _select(place);
        },
      );
    }
    final query = _controller.text.trim();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isOrigin ? 'Choose starting point' : 'Choose destination',
        ),
        toolbarHeight: 76,
      ),
      body: MaxWidth(
        maxWidth: 720,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search places in Manila',
                      helperText:
                          'OpenStreetMap Nominatim · public rate limits apply',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: _controller.clear,
                              icon: const Icon(Icons.close),
                            ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _SearchActionRow(
                    icon: Icons.map_outlined,
                    title: 'Pin on map',
                    onTap: _chooseOnMap,
                  ),
                  _SearchActionRow(
                    icon: Icons.my_location,
                    title: 'Use my location',
                    onTap: _useMyLocation,
                  ),
                  if (_userLocation != null)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Using your current location as this point.',
                        style: TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: PlaceFilter.values.map((filter) {
                  final label = switch (filter) {
                    PlaceFilter.all => 'All',
                    PlaceFilter.stations => 'Stations',
                    PlaceFilter.stops => 'Stops',
                    PlaceFilter.landmarks => 'Landmarks',
                  };
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _filter == filter,
                      selectedColor: const Color(0xFFF8E9EB),
                      side: const BorderSide(color: Color(0xFFE9E5E5)),
                      labelStyle: TextStyle(
                        color: _filter == filter
                            ? const Color(0xFF701C2B)
                            : const Color(0xFF77747A),
                        fontWeight: FontWeight.w700,
                      ),
                      onSelected: (_) {
                        setState(() => _filter = filter);
                        if (query.isNotEmpty) _loadMatches(query);
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: _buildSuggestions(query)),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestions(String query) {
    if (query.isEmpty) {
      final saved = _savedPlaces.values.toList();
      final recent = _recentPlaces
          .where((place) => !_savedPlaces.containsKey(place.id))
          .take(5)
          .toList();
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          if (saved.isNotEmpty) ...[
            const _SectionLabel('Saved places'),
            for (final place in saved) _suggestionTile(place, query),
          ],
          const _SectionLabel('Recent searches'),
          if (recent.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Your recent searches will appear here.'),
            )
          else
            for (final place in recent) _suggestionTile(place, query),
        ],
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 38),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => _loadMatches(query),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_results.isEmpty) {
      return const Center(child: Text('No places found in Manila'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        _SectionLabel('${_results.length} places in Manila'),
        for (final place in _results) _suggestionTile(place, query),
      ],
    );
  }

  Widget _suggestionTile(Place place, String query) {
    final icon = switch (place.type) {
      PlaceType.station => Icons.train,
      PlaceType.stop => Icons.directions_bus,
      PlaceType.landmark => Icons.account_balance,
      PlaceType.school => Icons.school,
      PlaceType.area => Icons.place,
    };
    final distance = _userLocation == null
        ? null
        : const Distance().as(
            LengthUnit.Kilometer,
            _userLocation!,
            place.location,
          );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ListTile(
        minTileHeight: 76,
        leading: Icon(icon, color: const Color(AppConfig.primaryColor)),
        title: RichText(
          text: _highlightMatch(place.name, query),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${place.area} · ${_typeLabel(place.type)}'),
            Wrap(
              spacing: 5,
              children: [
                for (final mode in place.transportModes.take(3)) _ModeTag(mode),
                if (place.transportModes.isEmpty)
                  const _ModeTag('Modes not listed'),
              ],
            ),
          ],
        ),
        isThreeLine: true,
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (distance != null)
              Tooltip(
                message: 'Approximate straight-line distance',
                child: Text('~${distance.toStringAsFixed(1)} km'),
              ),
            IconButton(
              tooltip: _savedPlaces.containsKey(place.id)
                  ? 'Remove saved place'
                  : 'Save place',
              onPressed: () => setState(() {
                if (_savedPlaces.containsKey(place.id)) {
                  _savedPlaces.remove(place.id);
                } else {
                  _savedPlaces[place.id] = place;
                }
              }),
              icon: Icon(
                _savedPlaces.containsKey(place.id)
                    ? Icons.bookmark
                    : Icons.bookmark_add_outlined,
                color: const Color(0xFF7A1226),
              ),
            ),
          ],
        ),
        onTap: () => _select(place),
      ),
    );
  }
}

class InlineLocationSearchField extends StatefulWidget {
  const InlineLocationSearchField({
    super.key,
    required this.isOrigin,
    required this.currentPlace,
    required this.otherPlace,
    required this.onSelected,
    this.onClear,
    this.repository,
    this.mapController,
    this.mapReady,
    this.mapCenter,
    this.pinMode,
  });

  final bool isOrigin;
  final Place? currentPlace;
  final Place? otherPlace;
  final ValueChanged<Place> onSelected;
  final VoidCallback? onClear;
  final PlaceRepository? repository;
  final MapController? mapController;
  final ValueListenable<bool>? mapReady;
  final ValueListenable<LatLng>? mapCenter;
  final ValueNotifier<bool>? pinMode;

  @override
  InlineLocationSearchFieldState createState() =>
      InlineLocationSearchFieldState();
}

class InlineLocationSearchFieldState extends State<InlineLocationSearchField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final Object _tapRegionGroupId = Object();
  late final PlaceRepository _repository;
  Timer? _debounce;
  List<Place> _results = const [];
  int _searchRevision = 0;
  Place? _selectedArea;
  PlaceFilter _filter = PlaceFilter.all;
  String? _error;
  bool _loading = false;
  bool _expanded = false;
  int _highlightedIndex = -1;
  OverlayEntry? _pinOverlay;
  Completer<Place?>? _pinCompleter;

  String get _query => _controller.text.trim();

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? defaultPlaceRepository;
    _controller.text = widget.currentPlace?.name ?? '';
    _controller.addListener(_scheduleSearch);
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant InlineLocationSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus && oldWidget.currentPlace != widget.currentPlace) {
      _controller.text = widget.currentPlace?.name ?? '';
    }
  }

  void focusSearch() {
    _focusNode.requestFocus();
    _openSearch();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus) {
      setState(() => _expanded = true);
    }
  }

  void _openSearch() {
    if (!_expanded) {
      setState(() => _expanded = true);
      if (_controller.text == widget.currentPlace?.name) {
        _controller.clear();
      }
    }
    _scheduleSearch();
  }

  void _closeSearch() {
    if (!mounted) return;
    _debounce?.cancel();
    _searchRevision++;
    setState(() {
      _expanded = false;
      _selectedArea = null;
    });
    final selectedName = widget.currentPlace?.name ?? '';
    if (_controller.text != selectedName) {
      _controller
        ..removeListener(_scheduleSearch)
        ..text = selectedName
        ..addListener(_scheduleSearch);
    }
    QuickRouteScope.of(context).setPreviewPlace(null);
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    final requestRevision = ++_searchRevision;
    if (_selectedArea != null && _query == _selectedArea!.name) return;
    final query = _query;
    setState(() {
      _results = const [];
      _error = null;
      _highlightedIndex = -1;
      _loading = query.isNotEmpty;
      _selectedArea = null;
    });
    if (query.isEmpty) return;
    _debounce = Timer(_repository.debounceDuration, () {
      _loadMatches(query, requestRevision: requestRevision);
    });
  }

  Future<void> _loadMatches(String query, {int? requestRevision}) async {
    final activeRevision = requestRevision ?? ++_searchRevision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final matches = await _repository.search(query, filter: _filter);
      if (!mounted || activeRevision != _searchRevision || query != _query) {
        return;
      }
      setState(() {
        _results = matches;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || activeRevision != _searchRevision || query != _query) {
        return;
      }
      setState(() {
        _error = error is PlaceSearchException
            ? error.message
            : 'Place search is unavailable right now. Please retry.';
        _loading = false;
      });
      debugPrint('QuickRoute place search failed: $error');
    }
  }

  List<Place> get _areaStops {
    final area = _selectedArea;
    if (area == null) return const [];
    final stops =
        mockPlaces
            .where(
              (place) =>
                  place.id != area.id &&
                  (place.type == PlaceType.stop ||
                      place.type == PlaceType.station) &&
                  const Distance().as(
                        LengthUnit.Meter,
                        area.location,
                        place.location,
                      ) <=
                      1500,
            )
            .toList()
          ..sort(
            (a, b) => const Distance()
                .as(LengthUnit.Meter, area.location, a.location)
                .compareTo(
                  const Distance().as(
                    LengthUnit.Meter,
                    area.location,
                    b.location,
                  ),
                ),
          );
    return stops;
  }

  List<Place> get _emptySuggestions {
    final state = QuickRouteScope.of(context);
    if (_selectedArea != null) return _areaStops;
    final savedIds = state.savedPlaces.map((place) => place.id).toSet();
    return [
      ...state.savedPlaces,
      ...state.recentPlaces.where((place) => !savedIds.contains(place.id)),
    ];
  }

  List<Place> get _visibleSuggestions =>
      _query.isEmpty ? _emptySuggestions : _results;

  void _preview(Place place) {
    QuickRouteScope.of(context).setPreviewPlace(place);
    final controller = widget.mapController;
    if (controller != null && (widget.mapReady?.value ?? false)) {
      controller.move(place.location, controller.camera.zoom);
    }
  }

  void _moveHighlight(int delta) {
    final places = _visibleSuggestions;
    if (places.isEmpty) return;
    final next = _highlightedIndex < 0
        ? (delta > 0 ? 0 : places.length - 1)
        : (_highlightedIndex + delta).clamp(0, places.length - 1);
    setState(() => _highlightedIndex = next);
    _preview(places[next]);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _closeSearch();
      _focusNode.unfocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      final places = _visibleSuggestions;
      if (_highlightedIndex >= 0 && _highlightedIndex < places.length) {
        _select(places[_highlightedIndex]);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Future<void> _useMyLocation() async {
    try {
      final location = await const GeolocatorCurrentLocationService()
          .getCurrentLocation();
      if (!mounted) return;
      if (!_isInManila(location)) {
        setState(() => _error = 'QuickRoute covers Manila only');
        return;
      }
      _select(
        Place(
          id: 'current-location-${location.latitude}-${location.longitude}',
          name: 'Current location',
          area: 'Manila',
          type: PlaceType.landmark,
          location: location,
        ),
      );
    } on CurrentLocationFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = _locationMessage(failure.reason));
    }
  }

  bool _isInManila(LatLng point) {
    final bounds = MapConfig.bounds;
    return point.latitude >= bounds.southWest.latitude &&
        point.latitude <= bounds.northEast.latitude &&
        point.longitude >= bounds.southWest.longitude &&
        point.longitude <= bounds.northEast.longitude;
  }

  Future<void> _pinOnMap() async {
    final controller = widget.mapController;
    final mapReady = widget.mapReady;
    final mapCenter = widget.mapCenter;
    final pinMode = widget.pinMode;
    if (controller == null ||
        mapReady == null ||
        mapCenter == null ||
        pinMode == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The shared map is not available yet.')),
      );
      return;
    }
    pinMode.value = true;
    final completer = Completer<Place?>();
    late final OverlayEntry entry;
    var entryRemoved = false;
    void removeEntry() {
      if (!entryRemoved && entry.mounted) {
        entry.remove();
        entryRemoved = true;
      }
    }

    void finish(Place? place) {
      if (!completer.isCompleted) completer.complete(place);
    }

    entry = OverlayEntry(
      builder: (context) => Positioned.fill(
        child: PlaceMapPinScreen(
          mapController: controller,
          mapReady: mapReady,
          mapCenter: mapCenter,
          onCancel: () => finish(null),
          onConfirm: finish,
        ),
      ),
    );
    _pinOverlay = entry;
    _pinCompleter = completer;
    try {
      Overlay.of(context).insert(entry);
      final place = await completer.future;
      if (!mounted || place == null) return;
      _select(place);
    } finally {
      removeEntry();
      if (identical(_pinOverlay, entry)) _pinOverlay = null;
      if (identical(_pinCompleter, completer)) _pinCompleter = null;
      pinMode.value = false;
    }
  }

  Future<void> _toggleSaved(Place place) async {
    final state = QuickRouteScope.of(context);
    final wasSaved = state.savedPlaces.any((item) => item.id == place.id);
    await state.toggleSavedPlace(place);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(wasSaved ? 'Removed from saved places' : 'Saved'),
        action: wasSaved
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => state.toggleSavedPlace(place),
              ),
      ),
    );
  }

  void _select(Place place) {
    if (place.type == PlaceType.area) {
      setState(() {
        _selectedArea = place;
        _results = _areaStopsFor(place);
        _highlightedIndex = -1;
        _loading = false;
      });
      return;
    }
    QuickRouteScope.of(context)
      ..setPreviewPlace(null)
      ..recordRecentPlace(place);
    widget.onSelected(place);
    _controller
      ..removeListener(_scheduleSearch)
      ..text = place.name
      ..addListener(_scheduleSearch);
    setState(() {
      _expanded = false;
      _selectedArea = null;
      _highlightedIndex = -1;
    });
    _focusNode.unfocus();
  }

  List<Place> _areaStopsFor(Place area) {
    final stops =
        mockPlaces
            .where(
              (place) =>
                  place.id != area.id &&
                  (place.type == PlaceType.stop ||
                      place.type == PlaceType.station) &&
                  const Distance().as(
                        LengthUnit.Meter,
                        area.location,
                        place.location,
                      ) <=
                      1500,
            )
            .toList()
          ..sort(
            (a, b) => const Distance()
                .as(LengthUnit.Meter, area.location, a.location)
                .compareTo(
                  const Distance().as(
                    LengthUnit.Meter,
                    area.location,
                    b.location,
                  ),
                ),
          );
    return stops;
  }

  @override
  void dispose() {
    if (_pinCompleter case final completer? when !completer.isCompleted) {
      completer.complete(null);
    }
    _debounce?.cancel();
    _searchRevision++;
    _controller
      ..removeListener(_scheduleSearch)
      ..dispose();
    _focusNode
      ..removeListener(_handleFocusChange)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = QuickRouteScope.of(context);
    final query = _query;
    final suggestions = _visibleSuggestions;
    return TapRegion(
      groupId: _tapRegionGroupId,
      onTapOutside: (_) {
        if (!_expanded) return;
        _focusNode.unfocus();
        _closeSearch();
      },
      child: TextFieldTapRegion(
        groupId: _tapRegionGroupId,
        consumeOutsideTaps: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.isOrigin ? 'FROM' : 'TO',
              style: const TextStyle(
                color: Color(0xFF77747A),
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
            if (_expanded && query.isNotEmpty && !_loading && _error == null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    label: suggestions.isEmpty
                        ? 'No place suggestions'
                        : '${suggestions.length} place suggestions',
                    child: Text(
                      suggestions.isEmpty
                          ? 'No places found'
                          : '${suggestions.length} suggestions',
                      style: const TextStyle(
                        color: Color(0xFF77747A),
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const Text(
                    'OpenStreetMap Nominatim · public rate limits apply',
                    style: TextStyle(color: Color(0xFF77747A), fontSize: 10),
                  ),
                ],
              ),
            const SizedBox(height: 4),
            Focus(
              onKeyEvent: _handleKey,
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                onTap: _openSearch,
                onSubmitted: (_) {
                  if (suggestions.isNotEmpty) {
                    _select(
                      suggestions[_highlightedIndex < 0
                          ? 0
                          : _highlightedIndex.clamp(0, suggestions.length - 1)],
                    );
                  }
                },
                decoration: InputDecoration(
                  prefixIcon: Icon(
                    widget.isOrigin ? Icons.trip_origin : Icons.place,
                    color: const Color(0xFF7A1226),
                  ),
                  hintText: widget.isOrigin
                      ? 'Choose starting point'
                      : 'Choose destination',
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: widget.currentPlace == null || _expanded
                              ? 'Clear search'
                              : 'Clear location',
                          onPressed: widget.currentPlace != null && !_expanded
                              ? widget.onClear
                              : _controller.clear,
                          icon: const Icon(Icons.close),
                        ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
              ),
            ),
            if (_expanded) ...[
              const SizedBox(height: 6),
              _buildSuggestionPanel(state, suggestions, query),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionPanel(
    QuickRouteState state,
    List<Place> suggestions,
    String query,
  ) => Material(
    color: Colors.white,
    elevation: 3,
    borderRadius: BorderRadius.circular(14),
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _selectedArea != null
                ? 'Nearest stops to ${_selectedArea!.name}'
                : widget.isOrigin
                ? 'Choose starting point'
                : 'Choose destination',
            style: const TextStyle(
              color: Color(0xFF252326),
              fontWeight: FontWeight.w800,
            ),
          ),
          if (widget.isOrigin && _selectedArea == null && query.isEmpty)
            _SearchActionRow(
              icon: Icons.my_location,
              title: 'Use my location',
              onTap: _useMyLocation,
            ),
          if (_selectedArea == null && query.isEmpty)
            _SearchActionRow(
              icon: Icons.map_outlined,
              title: 'Pin on map',
              onTap: _pinOnMap,
            ),
          if (query.isNotEmpty || _selectedArea != null) ...[
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.start,
              spacing: 6,
              children: PlaceFilter.values.map((filter) {
                final label = switch (filter) {
                  PlaceFilter.all => 'All',
                  PlaceFilter.stations => 'Stations',
                  PlaceFilter.stops => 'Stops',
                  PlaceFilter.landmarks => 'Places',
                };
                return ChoiceChip(
                  label: Text(label),
                  selected: filter == _filter,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() => _filter = filter);
                    if (query.isNotEmpty) _loadMatches(query);
                  },
                );
              }).toList(),
            ),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_error!),
                  TextButton(
                    onPressed: () => _loadMatches(query),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          else if (_selectedArea != null && suggestions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Choose a specific stop or place near ${_selectedArea!.name}.',
              ),
            )
          else if (suggestions.isEmpty && query.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('No places found in Manila.'),
                  TextButton.icon(
                    onPressed: _pinOnMap,
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Pin on map'),
                  ),
                ],
              ),
            )
          else if (suggestions.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 344),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: suggestions.length,
                itemBuilder: (context, index) {
                  final place = suggestions[index];
                  final selected = index == _highlightedIndex;
                  final other = widget.otherPlace;
                  final distance = other == null
                      ? null
                      : const Distance().as(
                          LengthUnit.Meter,
                          place.location,
                          other.location,
                        );
                  return SizedBox(
                    height: 56,
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            button: true,
                            selected: selected,
                            label: '${place.name}, ${_typeLabel(place.type)}',
                            child: InkWell(
                              onHover: (hovering) {
                                if (!hovering) return;
                                setState(() => _highlightedIndex = index);
                                _preview(place);
                              },
                              onTapDown: (_) => _select(place),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? const Color(0xFFF8E9EB)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    Icon(_placeIcon(place.type), size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          RichText(
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            text: _highlightMatch(
                                              place.name,
                                              query,
                                            ),
                                          ),
                                          Text(
                                            '${place.area} · ${_typeLabel(place.type)}'
                                            '${distance == null ? '' : ' · ${distance < 1000 ? '${distance.round()} m' : '${(distance / 1000).toStringAsFixed(1)} km'}'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Color(0xFF77747A),
                                              fontSize: 11,
                                            ),
                                          ),
                                          SizedBox(
                                            height: 22,
                                            child: Row(
                                              children: [
                                                for (final mode
                                                    in place.transportModes
                                                        .take(2))
                                                  Flexible(
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            right: 4,
                                                          ),
                                                      child: _ModeTag(mode),
                                                    ),
                                                  ),
                                                if (place
                                                        .transportModes
                                                        .length >
                                                    2)
                                                  Flexible(
                                                    child: _ModeTag(
                                                      '+${place.transportModes.length - 2}',
                                                    ),
                                                  ),
                                              ],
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
                        ),
                        IconButton(
                          tooltip:
                              state.savedPlaces.any(
                                (saved) => saved.id == place.id,
                              )
                              ? 'Remove saved place'
                              : 'Save place',
                          onPressed: () => _toggleSaved(place),
                          icon: Icon(
                            state.savedPlaces.any(
                                  (saved) => saved.id == place.id,
                                )
                                ? Icons.bookmark
                                : Icons.bookmark_add_outlined,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            )
          else if (query.isEmpty) ...[
            if (state.savedPlaces.isNotEmpty) ...[
              const _SectionLabel('Saved places'),
              for (final place in state.savedPlaces.take(3))
                _compactSuggestion(place),
            ],
            if (state.recentPlaces.isNotEmpty) ...[
              Row(
                children: [
                  const Expanded(child: _SectionLabel('Recent searches')),
                  TextButton(
                    onPressed: state.clearRecentPlaces,
                    child: const Text('Clear'),
                  ),
                ],
              ),
              for (final place
                  in state.recentPlaces
                      .where(
                        (place) => !state.savedPlaces.any(
                          (saved) => saved.id == place.id,
                        ),
                      )
                      .take(3))
                _compactSuggestion(place),
            ],
          ],
        ],
      ),
    ),
  );

  Widget _compactSuggestion(Place place) => MouseRegion(
    onHover: (_) => _preview(place),
    child: InkWell(
      onTapDown: (_) => _select(place),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(_placeIcon(place.type)),
        title: Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );

  IconData _placeIcon(PlaceType type) => switch (type) {
    PlaceType.station => Icons.train,
    PlaceType.stop => Icons.directions_bus,
    PlaceType.landmark => Icons.account_balance,
    PlaceType.school => Icons.school,
    PlaceType.area => Icons.place,
  };
}

class _SearchActionRow extends StatelessWidget {
  const _SearchActionRow({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: const Color(0xFF7A1226)),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: AppConfig.spacing12,
      bottom: AppConfig.spacing8,
    ),
    child: Text(
      title.toUpperCase(),
      style: const TextStyle(
        color: Color(AppConfig.mutedTextColor),
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
      ),
    ),
  );
}

class _ModeTag extends StatelessWidget {
  const _ModeTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: const Color(0xFFFAF9F6),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFE9E5E5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_modeIcon(label), size: 14, color: const Color(0xFF77747A)),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF77747A),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  IconData _modeIcon(String mode) {
    final normalized = mode.toLowerCase();
    if (normalized.contains('lrt') || normalized.contains('train')) {
      return Icons.train;
    }
    if (normalized.contains('walk')) return Icons.directions_walk;
    if (normalized.contains('bus')) return Icons.directions_bus;
    if (normalized.contains('jeep')) return Icons.airport_shuttle;
    return Icons.directions_transit;
  }
}

class PlaceMapPinScreen extends StatefulWidget {
  const PlaceMapPinScreen({
    super.key,
    required this.mapController,
    required this.mapReady,
    required this.mapCenter,
    required this.onCancel,
    required this.onConfirm,
  });

  final MapController mapController;
  final ValueListenable<bool> mapReady;
  final ValueListenable<LatLng> mapCenter;
  final VoidCallback onCancel;
  final ValueChanged<Place> onConfirm;

  @override
  State<PlaceMapPinScreen> createState() => PlaceMapPinScreenState();
}

class PlaceMapPinScreenState extends State<PlaceMapPinScreen> {
  late final LatLng _homeCenter = mockPlaces
      .firstWhere((place) => place.id == 'sampaloc')
      .location;
  late LatLng _point = widget.mapCenter.value;
  LatLng? _pendingPoint;
  Timer? _cameraUpdateTimer;
  bool _mapReady = false;
  late final VoidCallback _centerListener;
  late final VoidCallback _readyListener;

  @override
  void initState() {
    super.initState();
    _mapReady = widget.mapReady.value;
    _centerListener = () => _schedulePointUpdate(widget.mapCenter.value);
    _readyListener = () {
      if (mounted) setState(() => _mapReady = widget.mapReady.value);
    };
    widget.mapCenter.addListener(_centerListener);
    widget.mapReady.addListener(_readyListener);
  }

  void _schedulePointUpdate(LatLng point) {
    _pendingPoint = point;
    _cameraUpdateTimer?.cancel();
    _cameraUpdateTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted || _pendingPoint == null) return;
      _setPoint(_pendingPoint!);
    });
  }

  void _setPoint(LatLng point) {
    final bounds = MapConfig.bounds;
    if (point.latitude < bounds.southWest.latitude ||
        point.latitude > bounds.northEast.latitude ||
        point.longitude < bounds.southWest.longitude ||
        point.longitude > bounds.northEast.longitude ||
        point == _point) {
      return;
    }
    setState(() => _point = point);
  }

  Place get _nearestPlace => mockPlaces.reduce(
    (first, second) =>
        const Distance().as(LengthUnit.Meter, _point, first.location) <
            const Distance().as(LengthUnit.Meter, _point, second.location)
        ? first
        : second,
  );

  String get _nearbyPlaceName {
    final distance = const Distance().as(
      LengthUnit.Meter,
      _point,
      _nearestPlace.location,
    );
    return distance <= 150 ? _nearestPlace.name : 'Pinned location';
  }

  void _zoomBy(double amount) {
    if (!_mapReady) return;
    final camera = widget.mapController.camera;
    widget.mapController.move(
      camera.center,
      (camera.zoom + amount)
          .clamp(MapConfig.minZoom, MapConfig.maxZoom)
          .toDouble(),
    );
  }

  void _recenter() {
    if (!_mapReady) return;
    widget.mapController.move(_homeCenter, 15);
    _setPoint(_homeCenter);
  }

  @override
  void dispose() {
    _cameraUpdateTimer?.cancel();
    widget.mapCenter.removeListener(_centerListener);
    widget.mapReady.removeListener(_readyListener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return SizedBox.expand(
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: AppBar(
                title: const Text('Pin on map'),
                leading: IconButton(
                  tooltip: 'Back to search',
                  onPressed: widget.onCancel,
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
            ),
          ),
          Positioned(
            top: topInset + kToolbarHeight + 16,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Material(
                    color: const Color(0xFFFFF9F0),
                    elevation: 3,
                    borderRadius: BorderRadius.circular(14),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        'Move the map to place the pin',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            top: topInset + kToolbarHeight,
            child: const Center(
              child: IgnorePointer(
                child: Icon(
                  Icons.location_on,
                  size: 48,
                  color: Color(0xFF7A1226),
                  shadows: [Shadow(color: Colors.white, blurRadius: 4)],
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Card(
                    color: const Color(0xFFFAF9F6),
                    elevation: 5,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _nearbyPlaceName,
                            style: const TextStyle(
                              color: Color(0xFF252326),
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${_nearestPlace.area} · ${_point.latitude.toStringAsFixed(5)}, ${_point.longitude.toStringAsFixed(5)}',
                            style: const TextStyle(
                              color: Color(0xFF77747A),
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Zoom out',
                                onPressed: _mapReady ? () => _zoomBy(-1) : null,
                                icon: const Icon(Icons.remove),
                              ),
                              IconButton(
                                tooltip: 'Zoom in',
                                onPressed: _mapReady ? () => _zoomBy(1) : null,
                                icon: const Icon(Icons.add),
                              ),
                              IconButton(
                                tooltip: 'Recenter on Sampaloc',
                                onPressed: _mapReady ? _recenter : null,
                                icon: const Icon(Icons.my_location),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: widget.onCancel,
                                child: const Text('Cancel'),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(64, 52),
                                ),
                                onPressed: () => widget.onConfirm(
                                  _placeAt(_point, name: _nearbyPlaceName),
                                ),
                                icon: const Icon(Icons.check),
                                label: const Text('Confirm'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Place _placeAt(LatLng point, {required String name}) {
  final closest = mockPlaces.reduce(
    (first, second) =>
        const Distance().as(LengthUnit.Meter, point, first.location) <
            const Distance().as(LengthUnit.Meter, point, second.location)
        ? first
        : second,
  );
  if (name == closest.name &&
      const Distance().as(LengthUnit.Meter, point, closest.location) <= 150) {
    return closest;
  }
  return Place(
    id: 'pin-${point.latitude.toStringAsFixed(5)}-${point.longitude.toStringAsFixed(5)}',
    name: name,
    area: closest.area,
    type: PlaceType.landmark,
    location: point,
    transportModes: closest.transportModes,
  );
}

String _typeLabel(PlaceType type) => switch (type) {
  PlaceType.station => 'Station',
  PlaceType.stop => 'Transit stop',
  PlaceType.landmark => 'Landmark',
  PlaceType.school => 'School',
  PlaceType.area => 'Area',
};

String _locationMessage(LocationFailureReason reason) => switch (reason) {
  LocationFailureReason.serviceDisabled =>
    'Turn on location services and retry.',
  LocationFailureReason.permissionDenied =>
    'Allow location permission and retry.',
  LocationFailureReason.permissionDeniedForever =>
    'Enable location permission for QuickRoute in app settings.',
  LocationFailureReason.permissionRequestInProgress =>
    'A location permission request is already in progress.',
  LocationFailureReason.permissionConfiguration =>
    'Location access is not configured for this app.',
  LocationFailureReason.timeout => 'Location request timed out. Try again.',
  LocationFailureReason.unavailable => 'Current location is unavailable.',
};

TextSpan _highlightMatch(String name, String query) {
  final index = name.toLowerCase().indexOf(query.toLowerCase());
  if (index < 0 || query.isEmpty) return TextSpan(text: name);
  return TextSpan(
    style: const TextStyle(color: Colors.black87),
    children: [
      TextSpan(text: name.substring(0, index)),
      TextSpan(
        text: name.substring(index, index + query.length),
        style: const TextStyle(
          color: Color(0xFFA3162E),
          fontWeight: FontWeight.w900,
        ),
      ),
      TextSpan(text: name.substring(index + query.length)),
    ],
  );
}
