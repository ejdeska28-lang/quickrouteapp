import 'package:latlong2/latlong.dart';

enum PlaceType { station, stop, landmark, school, area }

enum PlaceFilter { all, stations, stops, landmarks }

class Place {
  const Place({
    required this.id,
    required this.name,
    required this.area,
    required this.type,
    required this.location,
    this.transportModes = const [],
    this.accessibility,
    this.distanceKm,
  });

  final String id;
  final String name;
  final String area;
  final PlaceType type;
  final LatLng location;
  final List<String> transportModes;
  final String? accessibility;
  final double? distanceKm;

  String get searchableText => '$name $area ${type.name}';
}

abstract interface class PlaceRepository {
  Duration get debounceDuration;

  Future<List<Place>> search(
    String query, {
    PlaceFilter filter = PlaceFilter.all,
  });

  List<Place> getRecentPlaces();

  List<Place> getSavedPlaces();
}

class MockPlaceRepository implements PlaceRepository {
  MockPlaceRepository({required this.places});

  final List<Place> places;

  @override
  Duration get debounceDuration => const Duration(milliseconds: 250);

  @override
  Future<List<Place>> search(
    String query, {
    PlaceFilter filter = PlaceFilter.all,
  }) async {
    final normalizedQuery = normalizePlaceText(query.trim());
    final matches = places.where((place) {
      if (!_matchesFilter(place, filter)) return false;
      if (normalizedQuery.isEmpty) return true;
      return normalizePlaceText(place.searchableText).contains(normalizedQuery);
    }).toList();

    if (normalizedQuery.isEmpty) return matches;
    matches.sort((a, b) {
      final aText = normalizePlaceText(a.searchableText);
      final bText = normalizePlaceText(b.searchableText);
      final aRank = aText.startsWith(normalizedQuery)
          ? 0
          : normalizePlaceText(a.name).startsWith(normalizedQuery)
          ? 1
          : 2;
      final bRank = bText.startsWith(normalizedQuery)
          ? 0
          : normalizePlaceText(b.name).startsWith(normalizedQuery)
          ? 1
          : 2;
      final rankOrder = aRank.compareTo(bRank);
      return rankOrder == 0 ? a.name.compareTo(b.name) : rankOrder;
    });
    return matches;
  }

  @override
  List<Place> getRecentPlaces() =>
      _placesByIds(['eac', 'quiapo-church', 'lawton', 'robinsons-manila']);

  @override
  List<Place> getSavedPlaces() => _placesByIds(['sampaloc', 'eac']);

  List<Place> _placesByIds(List<String> ids) =>
      places.where((place) => ids.contains(place.id)).toList();

  bool _matchesFilter(Place place, PlaceFilter filter) => switch (filter) {
    PlaceFilter.all => true,
    PlaceFilter.stations => place.type == PlaceType.station,
    PlaceFilter.stops => place.type == PlaceType.stop,
    PlaceFilter.landmarks =>
      place.type == PlaceType.landmark ||
          place.type == PlaceType.school ||
          place.type == PlaceType.area,
  };
}

String normalizePlaceText(String value) => value
    .toLowerCase()
    .replaceAll(RegExp('[áàâäãå]'), 'a')
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[íìîï]'), 'i')
    .replaceAll(RegExp('[óòôöõ]'), 'o')
    .replaceAll(RegExp('[úùûü]'), 'u')
    .replaceAll('ñ', 'n');
