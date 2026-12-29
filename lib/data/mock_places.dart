import 'package:latlong2/latlong.dart';

import 'place_repository.dart';

const mockPlaces = <Place>[
  Place(
    id: 'bambang',
    name: 'Bambang Station',
    area: 'Santa Cruz',
    type: PlaceType.station,
    location: LatLng(14.6109, 120.982),
    transportModes: ['LRT-1'],
    accessibility: 'Elevator availability not verified',
    distanceKm: 0.8,
  ),
  Place(
    id: 'doroteo-jose',
    name: 'Doroteo Jose Station',
    area: 'Santa Cruz',
    type: PlaceType.station,
    location: LatLng(14.6053, 120.982),
    transportModes: ['LRT-1'],
    accessibility: 'Elevator availability not verified',
  ),
  Place(
    id: 'carriedo',
    name: 'Carriedo Station',
    area: 'Santa Cruz',
    type: PlaceType.station,
    location: LatLng(14.5991, 120.981),
    transportModes: ['LRT-1'],
    accessibility: 'Elevator availability not verified',
  ),
  Place(
    id: 'central-terminal',
    name: 'Central Terminal Station',
    area: 'Ermita',
    type: PlaceType.station,
    location: LatLng(14.5928, 120.982),
    transportModes: ['LRT-1'],
  ),
  Place(
    id: 'united-nations',
    name: 'United Nations Station',
    area: 'Ermita',
    type: PlaceType.station,
    location: LatLng(14.5828, 120.984),
    transportModes: ['LRT-1'],
  ),
  Place(
    id: 'pedro-gil-station',
    name: 'Pedro Gil Station',
    area: 'Malate',
    type: PlaceType.station,
    location: LatLng(14.5763, 120.988),
    transportModes: ['LRT-1'],
    accessibility: 'Elevator availability not verified',
  ),
  Place(
    id: 'taft-pedro-gil',
    name: 'Taft Avenue corner Pedro Gil',
    area: 'Malate',
    type: PlaceType.stop,
    location: LatLng(14.576, 120.989),
    transportModes: ['LRT-1', 'Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'pedro-gil-jeepney',
    name: 'Pedro Gil St. jeepney stop',
    area: 'Malate',
    type: PlaceType.stop,
    location: LatLng(14.575, 120.99),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'recto',
    name: 'Recto',
    area: 'Santa Cruz',
    type: PlaceType.stop,
    location: LatLng(14.6033, 120.9841),
    transportModes: ['LRT-2', 'Jeepney'],
  ),
  Place(
    id: 'lawton',
    name: 'Lawton',
    area: 'Ermita',
    type: PlaceType.stop,
    location: LatLng(14.589, 120.981),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'baclaran',
    name: 'Baclaran',
    area: 'Pasay boundary',
    type: PlaceType.station,
    location: LatLng(14.545, 120.998),
    transportModes: ['LRT-1'],
  ),
  Place(
    id: 'sampaloc',
    name: 'Sampaloc',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.609, 120.99),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
    distanceKm: 0.5,
  ),
  Place(
    id: 'españa-jeepney-stop',
    name: 'España Avenue jeepney stop',
    area: 'Sampaloc',
    type: PlaceType.stop,
    location: LatLng(14.6078, 120.9905),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'legarda-stop',
    name: 'Legarda Street stop',
    area: 'Sampaloc',
    type: PlaceType.stop,
    location: LatLng(14.6075, 120.995),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'taft-avenue',
    name: 'Taft Avenue',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.585, 120.985),
    transportModes: ['LRT-1', 'Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'rizal-avenue',
    name: 'Rizal Avenue',
    area: 'Santa Cruz',
    type: PlaceType.area,
    location: LatLng(14.602, 120.9825),
    transportModes: ['LRT-1', 'Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'pedro-gil-street',
    name: 'Pedro Gil Street',
    area: 'Malate',
    type: PlaceType.area,
    location: LatLng(14.576, 120.99),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'recto-avenue',
    name: 'Recto Avenue',
    area: 'Santa Cruz',
    type: PlaceType.area,
    location: LatLng(14.6033, 120.9841),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'intramuros',
    name: 'Intramuros',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.5896, 120.9747),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'rizal-park',
    name: 'Rizal Park',
    area: 'Ermita',
    type: PlaceType.landmark,
    location: LatLng(14.583, 120.978),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'quiapo-church',
    name: 'Quiapo Church',
    area: 'Quiapo',
    type: PlaceType.landmark,
    location: LatLng(14.5984, 120.983),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'divisoria',
    name: 'Divisoria',
    area: 'Tondo',
    type: PlaceType.area,
    location: LatLng(14.606, 120.97),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'binondo',
    name: 'Binondo',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.600, 120.974),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'santa-cruz',
    name: 'Santa Cruz',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.606, 120.982),
    transportModes: ['LRT-1', 'Jeepney', 'City bus (PUB)'],
  ),
  Place(
    id: 'ermita',
    name: 'Ermita',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.582, 120.982),
    transportModes: ['LRT-1', 'Jeepney', 'City bus (PUB)'],
  ),
  Place(
    id: 'malate',
    name: 'Malate',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.568, 120.99),
    transportModes: ['LRT-1', 'Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'paco',
    name: 'Paco',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.580, 120.999),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'tondo',
    name: 'Tondo',
    area: 'Manila',
    type: PlaceType.area,
    location: LatLng(14.620, 120.970),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'manila-city-hall',
    name: 'Manila City Hall',
    area: 'Ermita',
    type: PlaceType.landmark,
    location: LatLng(14.589, 120.981),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'manila-cathedral',
    name: 'Manila Cathedral',
    area: 'Intramuros',
    type: PlaceType.landmark,
    location: LatLng(14.591, 120.974),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'fort-santiago',
    name: 'Fort Santiago',
    area: 'Intramuros',
    type: PlaceType.landmark,
    location: LatLng(14.594, 120.971),
    transportModes: ['Jeepney', 'E-jeep'],
  ),
  Place(
    id: 'robinsons-manila',
    name: 'Robinsons Place Manila',
    area: 'Ermita',
    type: PlaceType.landmark,
    location: LatLng(14.576, 120.982),
    transportModes: ['LRT-1', 'Jeepney', 'City bus (PUB)'],
  ),
  Place(
    id: 'sm-city-manila',
    name: 'SM City Manila',
    area: 'Ermita',
    type: PlaceType.landmark,
    location: LatLng(14.590, 120.983),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'eac',
    name: 'EAC Manila',
    area: 'Ermita',
    type: PlaceType.school,
    location: LatLng(14.5824, 120.9863),
    transportModes: ['LRT-1', 'Jeepney', 'E-jeep', 'City bus (PUB)'],
    accessibility: 'Accessibility details not verified',
  ),
  Place(
    id: 'ust',
    name: 'UST',
    area: 'Sampaloc',
    type: PlaceType.school,
    location: LatLng(14.609, 120.99),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
  Place(
    id: 'pup-sta-mesa',
    name: 'PUP Sta. Mesa',
    area: 'Santa Mesa',
    type: PlaceType.school,
    location: LatLng(14.598, 121.01),
    transportModes: ['Jeepney', 'E-jeep', 'City bus (PUB)'],
  ),
];

const pinnedPlaceExactMatchMeters = 150.0;
const pinnedPlaceNearbyMatchMeters = 500.0;

Place nearestMockPlace(LatLng point) => mockPlaces.reduce(
  (first, second) =>
      const Distance().as(LengthUnit.Meter, point, first.location) <
          const Distance().as(LengthUnit.Meter, point, second.location)
      ? first
      : second,
);

String pinnedPlaceName(LatLng point) {
  final nearest = nearestMockPlace(point);
  final distance = const Distance().as(
    LengthUnit.Meter,
    point,
    nearest.location,
  );
  if (distance <= pinnedPlaceExactMatchMeters) return nearest.name;
  if (distance <= pinnedPlaceNearbyMatchMeters) return 'Near ${nearest.name}';
  return 'Pinned location';
}

String displayPlaceName(Place place) => place.name == 'Pinned location'
    ? pinnedPlaceName(place.location)
    : place.name;
