from __future__ import annotations

import csv
import json
import math
import os
import threading
from bisect import bisect_left
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from decimal import (
    Decimal,
    InvalidOperation,
    ROUND_CEILING,
    ROUND_FLOOR,
    ROUND_HALF_UP,
)
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import StringIO
from pathlib import Path
from typing import Literal
from urllib.error import URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen


PROJECT_ROOT = Path(__file__).resolve().parents[2]
DATA_ROOT = PROJECT_ROOT / "docs" / "data"
MAX_REQUEST_BODY_BYTES = 16 * 1024
DEFAULT_MAX_SNAP_DISTANCE_METERS = 1000
MAX_TRANSFER_WALK_METERS = 300
MAX_SHAPE_STOP_DISTANCE_METERS = 200
MAX_SHAPE_SEGMENT_DISTANCE_METERS = 5000
OSRM_REQUEST_TIMEOUT_SECONDS = 5
MIN_WAIT_ROAD_MINUTES = 5
MIN_WAIT_RAIL_MINUTES = 2
TRANSFER_PENALTY_MINUTES = 20
DATA_SOURCE = "Sakay.ph / DOTC GTFS"
DATA_VINTAGE = "2013-2015"
ESTIMATE_DISCLAIMER = (
    "Historical GTFS routes are estimates; current operation is unconfirmed. "
    "Service dates were extended during data preparation and do not confirm "
    "service. Official operating-hour references are not live departures or "
    "service status. Times and fares are estimates; walking distances are "
    "straight-line estimates."
)
LOCAL_WEB_DEV_ORIGIN = "http://localhost:7357"

TransitMode = Literal["lrt1", "lrt2", "bus", "jeepney"]
ROUTING_FARE_CLASS_IDS = frozenset({
    "ordinary_pub",
    "aircon_pub",
    "traditional_puj",
    "modern_electric_puj",
})
ROUTING_FARE_CLASSES_BY_MODE: dict[str, frozenset[str]] = {
    "bus": frozenset({"ordinary_pub", "aircon_pub"}),
    "jeepney": frozenset({"traditional_puj", "modern_electric_puj"}),
}
MANILA_TIMEZONE = timezone(timedelta(hours=8))


@dataclass(frozen=True)
class ServiceCalendar:
    weekdays: frozenset[int]
    start_date: date
    end_date: date

    def matches_estimate_date(self, service_date: date) -> bool:
        return (
            self.start_date <= service_date <= self.end_date
            and service_date.weekday() in self.weekdays
        )


@dataclass(frozen=True)
class FrequencyWindow:
    start_seconds: int
    end_seconds: int
    headway_seconds: int


@dataclass(frozen=True)
class RideSchedule:
    service_id: str | None
    departure_seconds: int | None
    duration_minutes: int | None
    frequencies: tuple[FrequencyWindow, ...]


@dataclass(frozen=True)
class Stop:
    id: str
    name: str
    latitude: float
    longitude: float


@dataclass(frozen=True)
class Route:
    id: str
    short_name: str
    long_name: str
    mode: TransitMode
    fare_class: str | None = None


@dataclass(frozen=True)
class RouteModeMetadata:
    mode: TransitMode
    fare_class: str | None


@dataclass(frozen=True)
class Ride:
    route: Route
    stops: tuple[Stop, ...]
    geometry: tuple[tuple[float, float], ...]
    geometry_source: str
    schedules: tuple[RideSchedule, ...] = ()

    def estimate(
        self,
        departure_time: datetime,
        calendars: dict[str, ServiceCalendar],
        *,
        allow_unconfirmed_late_night_road: bool = False,
    ) -> tuple[int | None, int] | None:
        second_of_day = (
            departure_time.hour * 3600
            + departure_time.minute * 60
            + departure_time.second
        )
        available: list[RideSchedule] = []
        for schedule in self.schedules:
            service_calendar = calendars.get(schedule.service_id or "")
            if schedule.service_id is not None and (
                service_calendar is None
                or not service_calendar.matches_estimate_date(
                    departure_time.date()
                )
            ):
                continue
            if schedule.frequencies:
                if not any(
                    window.start_seconds <= second_of_day < window.end_seconds
                    for window in schedule.frequencies
                ):
                    continue
            elif (
                schedule.departure_seconds is not None
                and schedule.departure_seconds < second_of_day
            ):
                continue
            available.append(schedule)

        if not available:
            if (
                allow_unconfirmed_late_night_road
                and self.route.mode in ("bus", "jeepney")
                and (departure_time.hour >= 23 or departure_time.hour < 5)
            ):
                durations = sorted(
                    schedule.duration_minutes
                    for schedule in self.schedules
                    if schedule.duration_minutes is not None
                )
                if durations:
                    return durations[len(durations) // 2], 0
            return None
        durations = [
            schedule.duration_minutes
            for schedule in available
            if schedule.duration_minutes is not None
        ]
        if not durations:
            return None
        durations.sort()
        duration = durations[len(durations) // 2]
        minimum_wait = (
            MIN_WAIT_RAIL_MINUTES
            if self.route.mode in ("lrt1", "lrt2")
            else MIN_WAIT_ROAD_MINUTES
        )
        headways = [
            window.headway_seconds
            for schedule in available
            for window in schedule.frequencies
            if window.start_seconds <= second_of_day < window.end_seconds
        ]
        if headways:
            return duration, max(
                minimum_wait,
                math.ceil(sum(headways) / len(headways) / 120),
            )
        exact_departures = [
            schedule.departure_seconds
            for schedule in available
            if schedule.departure_seconds is not None
        ]
        if exact_departures:
            return duration, max(
                minimum_wait,
                math.ceil((min(exact_departures) - second_of_day) / 60),
            )
        return duration, 0


@dataclass(frozen=True)
class _DistanceEstimate:
    meters: float | None
    source: str
    status: str


class RoadDistanceProvider:
    def __init__(
        self,
        driving_url: str | None = None,
        timeout_seconds: int = OSRM_REQUEST_TIMEOUT_SECONDS,
    ) -> None:
        self._driving_url = (
            os.getenv("QUICKROUTE_OSRM_DRIVING_URL")
            if driving_url is None
            else driving_url
        )
        self._timeout_seconds = timeout_seconds
        self._cache: dict[tuple[str, tuple[tuple[float, float], ...]], float] = {}
        self._request_locks: dict[
            tuple[str, tuple[tuple[float, float], ...]], threading.Lock
        ] = {}
        self._cache_lock = threading.Lock()

    def distance_for_ride(self, ride: Ride) -> _DistanceEstimate:
        if ride.geometry_source == "gtfs_shape":
            shape_distance = sum(
                haversine_meters(first[0], first[1], second[0], second[1])
                for first, second in zip(ride.geometry, ride.geometry[1:])
            )
            if math.isfinite(shape_distance) and shape_distance > 0:
                return _DistanceEstimate(
                    shape_distance,
                    "historical_gtfs_shape",
                    "available",
                )
        if not self._driving_url:
            return _DistanceEstimate(None, "unavailable", "missing_configuration")
        try:
            return _DistanceEstimate(
                self._osrm_distance(ride.stops),
                "osrm_driving_approximation",
                "available",
            )
        except _DistanceUnavailable as error:
            return _DistanceEstimate(None, "unavailable", error.status)

    def _osrm_distance(self, stops: tuple[Stop, ...]) -> float:
        if len(stops) < 2:
            raise _DistanceUnavailable("invalid_stop_sequence")
        try:
            parsed = urlsplit(self._driving_url or "")
            valid_port = parsed.port is None or 1 <= parsed.port <= 65535
        except ValueError as error:
            raise _DistanceUnavailable("invalid_configuration") from error
        if (
            parsed.scheme not in {"http", "https"}
            or parsed.hostname is None
            or parsed.username is not None
            or parsed.password is not None
            or parsed.query
            or parsed.fragment
            or not valid_port
        ):
            raise _DistanceUnavailable("invalid_configuration")

        base_path = parsed.path.rstrip("/")
        endpoint = (
            base_path
            if base_path.endswith("/route/v1/driving")
            else f"{base_path}/route/v1/driving"
        )
        coordinates = tuple(
            (stop.longitude, stop.latitude) for stop in stops
        )
        cache_key = (self._driving_url or "", coordinates)
        with self._cache_lock:
            request_lock = self._request_locks.setdefault(
                cache_key,
                threading.Lock(),
            )
        with request_lock:
            with self._cache_lock:
                cached = self._cache.get(cache_key)
            if cached is not None:
                return cached

            coordinate_path = ";".join(
                f"{longitude:.7f},{latitude:.7f}"
                for longitude, latitude in coordinates
            )
            query = urlencode(
                {
                    "overview": "false",
                    "steps": "false",
                    "alternatives": "false",
                }
            )
            request = Request(
                f"{parsed.scheme}://{parsed.netloc}{endpoint}/"
                f"{coordinate_path}?{query}",
                headers={"Accept": "application/json"},
            )
            try:
                with urlopen(request, timeout=self._timeout_seconds) as response:
                    payload = json.loads(response.read().decode("utf-8"))
            except (OSError, URLError, TimeoutError):
                raise _DistanceUnavailable("routing_failure") from None
            except (UnicodeDecodeError, json.JSONDecodeError):
                raise _DistanceUnavailable("invalid_response") from None

            distance = _osrm_route_distance(payload, coordinates)
            with self._cache_lock:
                self._cache[cache_key] = distance
            return distance


class _DistanceUnavailable(Exception):
    def __init__(self, status: str) -> None:
        self.status = status


@dataclass(frozen=True)
class _ItineraryCandidate:
    rides: tuple[Ride, ...]
    access_distance_meters: float = 0
    egress_distance_meters: float = 0


@dataclass(frozen=True)
class _ScoredItinerary:
    candidate: _ItineraryCandidate
    signature: tuple[tuple[str, str, str], ...]
    duration_minutes: int | None
    fares: dict[str, float | None]
    estimated_fare_minimum: float | None
    walking_distance_meters: int
    transfers: int
    stop_count: int


class TransitData:
    def __init__(
        self,
        stops: dict[str, Stop],
        routes: dict[str, Route],
        rides_by_origin: dict[str, list[Ride]],
        calendars: dict[str, ServiceCalendar] | None = None,
    ) -> None:
        self.stops = stops
        self.routes = routes
        self.rides_by_origin = rides_by_origin
        self.calendars = calendars or {}
        transfer_neighbours = {}
        for stop_id, stop in stops.items():
            neighbours = []
            for other in stops.values():
                distance = haversine_meters(
                    stop.latitude,
                    stop.longitude,
                    other.latitude,
                    other.longitude,
                )
                if other.id == stop_id or distance <= MAX_TRANSFER_WALK_METERS:
                    neighbours.append((other.id, distance))
            transfer_neighbours[stop_id] = tuple(neighbours)
        self._transfer_neighbours = transfer_neighbours
        self._rides_by_endpoints: dict[tuple[str, str], list[Ride]] = defaultdict(list)
        for origin_id, rides in rides_by_origin.items():
            for ride in rides:
                self._rides_by_endpoints[(origin_id, ride.stops[-1].id)].append(
                    ride
                )

    @classmethod
    def from_csv_strings(
        cls,
        *,
        stops_csv: str,
        routes_csv: str,
        trips_csv: str,
        stop_times_csv: str,
        route_modes_csv: str,
        shapes_csv: str = "",
        calendar_csv: str = "",
        frequencies_csv: str = "",
    ) -> "TransitData":
        stops = _load_stops_from_rows(_read_csv_text(stops_csv, "stops.txt"))
        route_modes = _load_route_modes_from_rows(
            _read_csv_text(route_modes_csv, "route_modes.csv")
        )
        routes = _load_routes_from_rows(
            _read_csv_text(routes_csv, "routes.txt"), route_modes
        )
        trips = _load_trips_from_rows(_read_csv_text(trips_csv, "trips.txt"), routes)
        trip_services = _load_trip_services_from_rows(
            _read_csv_text(trips_csv, "trips.txt")
        )
        trip_shapes = _load_trip_shapes_from_rows(
            _read_csv_text(trips_csv, "trips.txt")
        )
        stop_times = _load_stop_times_from_rows(
            _read_csv_text(stop_times_csv, "stop_times.txt"), trips, stops
        )
        shapes = (
            _load_shapes_from_rows(_read_csv_text(shapes_csv, "shapes.txt"))
            if shapes_csv.strip()
            else {}
        )
        calendars = (
            _load_calendars_from_rows(_read_csv_text(calendar_csv, "calendar.txt"))
            if calendar_csv.strip()
            else {}
        )
        _validate_trip_services(trip_services, calendars)
        trip_frequencies = (
            _load_frequencies_from_rows(
                _read_csv_text(frequencies_csv, "frequencies.txt"), trips
            )
            if frequencies_csv.strip()
            else {}
        )
        return cls(
            stops,
            routes,
            _build_rides(
                stops,
                routes,
                trips,
                stop_times,
                trip_shapes,
                shapes,
                trip_services,
                trip_frequencies,
            ),
            calendars,
        )

    @classmethod
    def load(cls, data_root: Path = DATA_ROOT) -> "TransitData":
        gtfs_root = data_root / "gtfs"
        stops = _load_stops(gtfs_root / "stops.txt")
        route_modes = _load_route_modes(data_root / "reference" / "route_modes.csv")
        routes = _load_routes(gtfs_root / "routes.txt", route_modes)
        trip_rows = _read_csv(gtfs_root / "trips.txt")
        trips = _load_trips_from_rows(trip_rows, routes, "trips.txt")
        trip_services = _load_trip_services_from_rows(trip_rows)
        trip_shapes = _load_trip_shapes_from_rows(trip_rows)
        stop_times = _load_stop_times(gtfs_root / "stop_times.txt", trips, stops)
        shapes = _load_shapes(gtfs_root / "shapes.txt")
        calendars = _load_calendars(gtfs_root / "calendar.txt")
        _validate_trip_services(trip_services, calendars)
        trip_frequencies = _load_frequencies(
            gtfs_root / "frequencies.txt", trips
        )
        return cls(
            stops,
            routes,
            _build_rides(
                stops,
                routes,
                trips,
                stop_times,
                trip_shapes,
                shapes,
                trip_services,
                trip_frequencies,
            ),
            calendars,
        )

    def nearest_stop(self, latitude: float, longitude: float) -> Stop:
        return min(
            self.stops.values(),
            key=lambda stop: haversine_meters(
                latitude, longitude, stop.latitude, stop.longitude
            ),
        )

    def nearby_stops(
        self, latitude: float, longitude: float, limit: int = 8
    ) -> list[tuple[Stop, float]]:
        candidates = [
            (
                stop,
                haversine_meters(
                    latitude, longitude, stop.latitude, stop.longitude
                ),
            )
            for stop in self.stops.values()
        ]
        candidates.sort(key=lambda candidate: (candidate[1], candidate[0].id))
        return candidates[:limit]

    def best_connected_stops(
        self,
        origin: tuple[float, float],
        destination: tuple[float, float],
        max_results: int,
        max_snap_distance_meters: int,
        departure_time: datetime | None = None,
        fare_calculator: FareCalculator | None = None,
    ) -> tuple[Stop, Stop, float, float, list[dict[str, object]]]:
        departure_time = departure_time or datetime.now(MANILA_TIMEZONE)
        origin_candidates = self.nearby_stops(*origin)
        destination_candidates = self.nearby_stops(*destination)
        candidate_pairs = [
            (origin_stop, origin_distance, destination_stop, destination_distance)
            for origin_stop, origin_distance in origin_candidates
            if origin_distance <= max_snap_distance_meters
            for destination_stop, destination_distance in destination_candidates
            if destination_distance <= max_snap_distance_meters
            and origin_stop.id != destination_stop.id
        ]
        candidate_pairs.sort(
            key=lambda pair: (
                pair[1] + pair[3],
                pair[0].id,
                pair[2].id,
            )
        )
        candidates_by_signature: dict[
            tuple[tuple[str, str, str], ...], _ItineraryCandidate
        ] = {}
        representative_pair: tuple[Stop, Stop, float, float] | None = None
        for (
            origin_stop,
            origin_distance,
            destination_stop,
            destination_distance,
        ) in candidate_pairs:
            itineraries = self._candidate_itineraries(
                origin_stop.id,
                destination_stop.id,
                departure_time,
            )
            if not itineraries:
                continue
            if representative_pair is None:
                representative_pair = (
                    origin_stop,
                    destination_stop,
                    origin_distance,
                    destination_distance,
                )
            for rides in itineraries:
                candidate = _ItineraryCandidate(
                    rides,
                    origin_distance,
                    destination_distance,
                )
                signature = self._itinerary_signature(rides)
                previous = candidates_by_signature.get(signature)
                if previous is None or (
                    candidate.access_distance_meters
                    + candidate.egress_distance_meters
                    < previous.access_distance_meters
                    + previous.egress_distance_meters
                ):
                    candidates_by_signature[signature] = candidate
            if len(candidates_by_signature) >= max(100, max_results * 10):
                break
        if representative_pair is not None:
            selected = self._select_itinerary_candidates(
                list(candidates_by_signature.values()),
                max_results,
                departure_time,
                fare_calculator,
            )
            routes = [
                self._itinerary_response(candidate.rides, departure_time)
                | {
                    "access_walking_distance_meters": round(
                        candidate.access_distance_meters
                    ),
                    "egress_walking_distance_meters": round(
                        candidate.egress_distance_meters
                    ),
                    "transfer_walking_distance_meters": sum(
                        int(walk["distance_meters"])
                        for walk in self._transfer_walks_for(candidate.rides)
                    ),
                }
                for candidate in selected
            ]
            return *representative_pair, routes

        origin_stop, origin_distance = origin_candidates[0]
        destination_stop, destination_distance = destination_candidates[0]
        return origin_stop, destination_stop, origin_distance, destination_distance, []

    def plan_stop_ids(
        self,
        origin_stop_id: str,
        destination_stop_id: str,
        max_results: int,
        departure_time: datetime | None = None,
        fare_calculator: FareCalculator | None = None,
    ) -> list[dict[str, object]]:
        departure_time = departure_time or datetime.now(MANILA_TIMEZONE)
        candidates = self._candidate_itineraries(
            origin_stop_id,
            destination_stop_id,
            departure_time,
        )
        return [
            self._itinerary_response(candidate.rides, departure_time)
            for candidate in self._select_itinerary_candidates(
                [
                    _ItineraryCandidate(candidate)
                    for candidate in candidates
                ],
                max_results,
                departure_time,
                fare_calculator,
            )
        ]

    def _candidate_itineraries(
        self,
        origin_stop_id: str,
        destination_stop_id: str,
        departure_time: datetime,
    ) -> list[tuple[Ride, ...]]:
        if origin_stop_id not in self.stops:
            raise ValueError("Origin stop was not found.")
        if destination_stop_id not in self.stops:
            raise ValueError("Destination stop was not found.")
        if origin_stop_id == destination_stop_id:
            return []

        candidates: list[tuple[Ride, ...]] = []
        seen: set[tuple[tuple[str, str, str], ...]] = set()

        def add_candidate(rides: tuple[Ride, ...]) -> None:
            key = tuple(
                (ride.route.id, ride.stops[0].id, ride.stops[-1].id)
                for ride in rides
            )
            if key not in seen:
                seen.add(key)
                candidates.append(rides)

        third_ride_origins = {
            origin_id
            for origin_id, end_id in self._rides_by_endpoints
            if end_id == destination_stop_id
        }
        possible_second_alightings = {destination_stop_id}
        for third_origin_id in third_ride_origins:
            possible_second_alightings.update(
                stop_id
                for stop_id, _ in self._transfer_neighbours[third_origin_id]
            )
        relevant_second_rides_by_origin = {
            origin_id: tuple(
                ride
                for second_alighting_id in possible_second_alightings
                for ride in self._rides_by_endpoints.get(
                    (origin_id, second_alighting_id), ()
                )
            )
            for origin_id in self.rides_by_origin
        }

        for first_ride in self.rides_by_origin.get(origin_stop_id, []):
            first_estimate = first_ride.estimate(
                departure_time,
                self.calendars,
                allow_unconfirmed_late_night_road=True,
            )
            if first_estimate is None:
                continue
            if first_ride.stops[-1].id == destination_stop_id:
                add_candidate((first_ride,))
                continue
            if first_estimate[0] is None:
                continue
            first_route_id = first_ride.route.id
            first_alighting_id = first_ride.stops[-1].id
            first_stop_ids = {stop.id for stop in first_ride.stops[:-1]}
            for second_origin_id, first_transfer_distance in (
                self._transfer_neighbours[first_alighting_id]
            ):
                second_departure = departure_time + timedelta(
                    minutes=(
                        first_estimate[0]
                        + first_estimate[1]
                        + self._walking_minutes(first_transfer_distance)
                    )
                )
                for second_ride in relevant_second_rides_by_origin.get(
                    second_origin_id, ()
                ):
                    if (
                        second_ride.route.id == first_route_id
                        or second_ride.stops[-1].id in first_stop_ids
                    ):
                        continue
                    second_estimate = second_ride.estimate(
                        second_departure,
                        self.calendars,
                        allow_unconfirmed_late_night_road=True,
                    )
                    if second_estimate is None or second_estimate[0] is None:
                        continue
                    if second_ride.stops[-1].id == destination_stop_id:
                        add_candidate((first_ride, second_ride))
                        continue

                    second_alighting_id = second_ride.stops[-1].id
                    for third_origin_id, second_transfer_distance in (
                        self._transfer_neighbours[second_alighting_id]
                    ):
                        third_departure = second_departure + timedelta(
                            minutes=(
                                second_estimate[0]
                                + second_estimate[1]
                                + self._walking_minutes(second_transfer_distance)
                            )
                        )
                        for third_ride in self._rides_by_endpoints.get(
                            (third_origin_id, destination_stop_id), []
                        ):
                            if third_ride.route.id in {
                                first_route_id,
                                second_ride.route.id,
                            }:
                                continue
                            third_estimate = third_ride.estimate(
                                third_departure,
                                self.calendars,
                                allow_unconfirmed_late_night_road=True,
                            )
                            if third_estimate is not None:
                                add_candidate(
                                    (first_ride, second_ride, third_ride)
                                )
        return candidates

    @staticmethod
    def _itinerary_signature(
        rides: tuple[Ride, ...],
    ) -> tuple[tuple[str, str, str], ...]:
        return tuple(
            (ride.route.id, ride.stops[0].id, ride.stops[-1].id)
            for ride in rides
        )

    def _itinerary_response(
        self,
        rides: tuple[Ride, ...],
        departure_time: datetime,
    ) -> dict[str, object]:
        ride_responses = []
        transfer_walks = self._transfer_walks_for(rides)
        transfer_walks_by_ride = {
            walk["after_ride_index"]: walk for walk in transfer_walks
        }
        ride_departure = departure_time
        for index, ride in enumerate(rides):
            estimate = ride.estimate(
                ride_departure,
                self.calendars,
                allow_unconfirmed_late_night_road=True,
            )
            ride_responses.append(
                _ride_response(ride, ride_departure, self.calendars)
            )
            if estimate is not None and estimate[0] is not None:
                ride_departure += timedelta(
                    minutes=estimate[0] + estimate[1]
                )
            walk = transfer_walks_by_ride.get(index)
            if walk is not None:
                ride_departure += timedelta(minutes=walk["estimated_minutes"])
        return {
            "transfers": len(rides) - 1,
            "rides": ride_responses,
            "transfer_walks": transfer_walks,
        }

    @staticmethod
    def _walking_minutes(distance_meters: float) -> int:
        return max(0, round(distance_meters * 1.3 / 1.2 / 60))

    def _transfer_walks_for(
        self,
        rides: tuple[Ride, ...],
    ) -> list[dict[str, object]]:
        transfer_walks = []
        for index, (ride, next_ride) in enumerate(zip(rides, rides[1:])):
            origin_stop = ride.stops[-1]
            destination_stop = next_ride.stops[0]
            distance_meters = haversine_meters(
                origin_stop.latitude,
                origin_stop.longitude,
                destination_stop.latitude,
                destination_stop.longitude,
            )
            if (
                origin_stop.id == destination_stop.id
                or distance_meters < 30
                or distance_meters > MAX_TRANSFER_WALK_METERS
            ):
                continue
            transfer_walks.append({
                "after_ride_index": index,
                "from_stop": _stop_response(origin_stop),
                "to_stop": _stop_response(destination_stop),
                "distance_meters": round(distance_meters),
                "estimated_minutes": self._walking_minutes(distance_meters),
            })
        return transfer_walks

    def _select_itinerary_candidates(
        self,
        candidates: list[_ItineraryCandidate],
        max_results: int,
        departure_time: datetime,
        fare_calculator: FareCalculator | None,
    ) -> list[_ItineraryCandidate]:
        if max_results <= 0 or not candidates:
            return []

        scored: list[_ScoredItinerary] = []
        for candidate in candidates:
            ride_departure = departure_time
            ride_minutes = 0
            duration_available = True
            transfer_walks = self._transfer_walks_for(candidate.rides)
            transfer_walk_minutes = sum(
                int(walk["estimated_minutes"]) for walk in transfer_walks
            )
            transfer_walks_by_ride = {
                int(walk["after_ride_index"]): walk for walk in transfer_walks
            }
            for index, ride in enumerate(candidate.rides):
                estimate = ride.estimate(
                    ride_departure,
                    self.calendars,
                    allow_unconfirmed_late_night_road=True,
                )
                if estimate is None or estimate[0] is None:
                    duration_available = False
                    break
                ride_minutes += estimate[0] + estimate[1]
                ride_departure += timedelta(
                    minutes=estimate[0] + estimate[1]
                )
                walk = transfer_walks_by_ride.get(index)
                if walk is not None:
                    ride_departure += timedelta(
                        minutes=int(walk["estimated_minutes"])
                    )
            access_meters = round(candidate.access_distance_meters)
            egress_meters = round(candidate.egress_distance_meters)
            transfer_walks = self._transfer_walks_for(candidate.rides)
            walking_meters = (
                access_meters
                + egress_meters
                + sum(int(walk["distance_meters"]) for walk in transfer_walks)
            )
            duration_minutes = (
                ride_minutes
                + math.ceil(access_meters / 75)
                + math.ceil(egress_meters / 75)
                + transfer_walk_minutes
                if duration_available
                else None
            )
            fare_quotes = (
                [fare_calculator.quote(ride) for ride in candidate.rides]
                if fare_calculator is not None
                else []
            )
            fares = {
                passenger: (
                    sum(float(quote[passenger]) for quote in fare_quotes)
                    if fare_quotes
                    and all(
                        quote is not None
                        and isinstance(quote.get(passenger), (int, float))
                        and math.isfinite(float(quote[passenger]))
                        for quote in fare_quotes
                    )
                    else None
                )
                for passenger in ("regular", "student", "senior", "pwd")
            }
            estimated_fare_minimum: float | None = None
            if fare_calculator is not None:
                ranges = [
                    fare_calculator.fare_range_for_ride(ride, quote)
                    for ride, quote in zip(candidate.rides, fare_quotes)
                ]
                route_range = _sum_fare_ranges(ranges)
                if (
                    route_range is not None
                    and route_range.get("status") == "provisional"
                ):
                    estimated_fare_minimum = float(route_range["minimum"])
            scored.append(
                _ScoredItinerary(
                    candidate,
                    self._itinerary_signature(candidate.rides),
                    duration_minutes,
                    fares,
                    estimated_fare_minimum,
                    walking_meters,
                    len(candidate.rides) - 1,
                    sum(len(ride.stops) - 1 for ride in candidate.rides),
                )
            )

        selected: list[_ScoredItinerary] = []
        selected_signatures: set[tuple[tuple[str, str, str], ...]] = set()

        def add_winner(candidate: _ScoredItinerary | None) -> None:
            if (
                candidate is not None
                and candidate.signature not in selected_signatures
                and len(selected) < max_results
            ):
                selected_signatures.add(candidate.signature)
                selected.append(candidate)

        def stable_tie_break(candidate: _ScoredItinerary) -> tuple[object, ...]:
            return (
                candidate.duration_minutes
                if candidate.duration_minutes is not None
                else math.inf,
                candidate.transfers,
                candidate.stop_count,
                candidate.walking_distance_meters,
                candidate.signature,
            )

        fastest_candidates = [
            candidate
            for candidate in scored
            if candidate.duration_minutes is not None
        ]
        fastest = (
            min(
                fastest_candidates,
                key=lambda candidate: (
                    candidate.duration_minutes,
                    candidate.transfers,
                    candidate.signature,
                ),
            )
            if fastest_candidates
            else None
        )
        add_winner(fastest)

        reduced_transfers = min(
            scored,
            key=lambda candidate: (
                candidate.duration_minutes
                + candidate.transfers * TRANSFER_PENALTY_MINUTES
                if candidate.duration_minutes is not None
                else math.inf,
                *stable_tie_break(candidate),
            ),
            default=None,
        )
        add_winner(reduced_transfers)

        estimated_fare_candidates = [
            candidate
            for candidate in scored
            if candidate.estimated_fare_minimum is not None
        ]
        estimated_cheapest = (
            min(
                estimated_fare_candidates,
                key=lambda candidate: (
                    candidate.estimated_fare_minimum,
                    *stable_tie_break(candidate),
                ),
            )
            if estimated_fare_candidates
            else None
        )
        add_winner(estimated_cheapest)

        modes = sorted({
            ride.route.mode
            for candidate in scored
            for ride in candidate.candidate.rides
        })
        for mode in modes:
            mode_candidates = [
                candidate
                for candidate in scored
                if candidate.candidate.rides
                and all(
                    ride.route.mode == mode
                    for ride in candidate.candidate.rides
                )
            ]
            mode_alternative = min(
                mode_candidates,
                key=lambda candidate: (
                    candidate.duration_minutes
                    if candidate.duration_minutes is not None
                    else math.inf,
                    *stable_tie_break(candidate),
                ),
                default=None,
            )
            add_winner(mode_alternative)

        passengers = ("regular", "student", "senior", "pwd")
        for passenger in passengers:
            known_fares = [
                candidate
                for candidate in scored
                if candidate.fares[passenger] is not None
            ]
            cheapest = (
                min(
                    known_fares,
                    key=lambda candidate: (
                        candidate.fares[passenger],
                        *stable_tie_break(candidate),
                    ),
                )
                if known_fares
                else None
            )
            add_winner(cheapest)

            optimal_candidates = [
                candidate
                for candidate in known_fares
                if candidate.duration_minutes is not None
            ]
            if optimal_candidates:
                min_time = min(
                    candidate.duration_minutes
                    for candidate in optimal_candidates
                )
                max_time = max(
                    candidate.duration_minutes
                    for candidate in optimal_candidates
                )
                min_fare = min(
                    candidate.fares[passenger]
                    for candidate in optimal_candidates
                )
                max_fare = max(
                    candidate.fares[passenger]
                    for candidate in optimal_candidates
                )
                min_transfers = min(
                    candidate.transfers for candidate in optimal_candidates
                )
                max_transfers = max(
                    candidate.transfers for candidate in optimal_candidates
                )
                min_walk = min(
                    candidate.walking_distance_meters
                    for candidate in optimal_candidates
                )
                max_walk = max(
                    candidate.walking_distance_meters
                    for candidate in optimal_candidates
                )

                def normalized(
                    value: float,
                    lower: float,
                    upper: float,
                ) -> float:
                    return 0 if lower == upper else (value - lower) / (upper - lower)

                def optimal_score(candidate: _ScoredItinerary) -> float:
                    return (
                        0.4
                        * normalized(
                            candidate.duration_minutes,
                            min_time,
                            max_time,
                        )
                        + 0.3
                        * normalized(
                            candidate.fares[passenger],
                            min_fare,
                            max_fare,
                        )
                        + 0.2
                        * normalized(
                            candidate.transfers,
                            min_transfers,
                            max_transfers,
                        )
                        + 0.1
                        * normalized(
                            candidate.walking_distance_meters,
                            min_walk,
                            max_walk,
                        )
                    )

                add_winner(
                    min(
                        optimal_candidates,
                        key=lambda candidate: (
                            optimal_score(candidate),
                            *stable_tie_break(candidate),
                        ),
                    )
                )

        remaining = sorted(scored, key=stable_tie_break)
        for candidate in remaining:
            add_winner(candidate)
            if len(selected) >= max_results:
                break
        return [candidate.candidate for candidate in selected]


class FareCalculator:
    def __init__(
        self,
        path: Path = DATA_ROOT / "reference" / "fare_config.json",
        road_distance_provider: RoadDistanceProvider | None = None,
    ) -> None:
        with path.open(encoding="utf-8") as source:
            decoded = json.load(source)
        if not isinstance(decoded, dict) or not isinstance(decoded.get("modes"), dict):
            raise ValueError("Fare configuration has no modes object.")
        self._modes = decoded["modes"]
        fare_categories = decoded.get("fare_categories")
        if not isinstance(fare_categories, dict):
            raise ValueError("Fare configuration has no fare_categories object.")
        self._fare_categories = fare_categories
        range_estimation = decoded.get("road_fare_range_estimation")
        self._road_fare_range_estimation = (
            range_estimation if isinstance(range_estimation, dict) else {}
        )
        self._road_distance_provider = (
            road_distance_provider or RoadDistanceProvider()
        )

    def fare_range_basis(
        self,
        mode: str,
        fare_class: str | None = None,
    ) -> dict[str, object]:
        scenario_ids = {
            "bus": ("ordinary_pub", "aircon_pub"),
            "jeepney": ("traditional_puj", "modern_electric_puj"),
        }.get(mode, ())
        if fare_class in scenario_ids:
            scenario_ids = (fare_class,)
        fare_categories = getattr(self, "_fare_categories", {})
        if not isinstance(fare_categories, dict):
            fare_categories = {}
        scenarios = []
        for scenario_id in scenario_ids:
            rule = fare_categories.get(scenario_id)
            if not isinstance(rule, dict):
                continue
            source = rule.get("source_document")
            effective_date = rule.get("effective_date")
            source_text = source if isinstance(source, str) else None
            scope = (
                "Metro Manila"
                if mode == "bus" and source_text and "Metro Manila" in source_text
                else (
                    "not stated in supplied source"
                    if mode == "jeepney"
                    else "not established"
                )
            )
            scenarios.append(
                {
                    "id": scenario_id,
                    "source_document": source_text,
                    "effective_date": (
                        effective_date
                        if isinstance(effective_date, str)
                        else None
                    ),
                    "applicable_area": scope,
                    "verification_status": rule.get("verification_status"),
                }
            )
        return {
            "passenger": "regular",
            "discounts_included": False,
            "scenario_schedules": scenarios,
        }

    def fare_range_for_ride(
        self,
        ride: Ride,
        quote: dict[str, object] | None,
    ) -> dict[str, object]:
        if ride.route.mode in ("lrt1", "lrt2"):
            regular = quote.get("regular") if quote is not None else None
            if (
                isinstance(regular, (int, float))
                and not isinstance(regular, bool)
                and math.isfinite(float(regular))
            ):
                return {
                    "currency": "PHP",
                    "minimum": float(regular),
                    "maximum": float(regular),
                    "status": "available",
                    "availability_reasons": [],
                    "fare_basis": {
                        "passenger": "regular",
                        "discounts_included": False,
                        "source": quote.get("source"),
                        "effective_date": quote.get("effective_date"),
                        "verification_status": quote.get(
                            "verification_status"
                        ),
                    },
                    "distance_source": "not_applicable",
                    "distance_status": "not_required",
                    "note": "Exact configured rail regular fare.",
                }
            return _unavailable_fare_range(ride, self, quote)
        return self._provisional_road_fare_range(ride, quote)

    def _provisional_road_fare_range(
        self,
        ride: Ride,
        quote: dict[str, object] | None,
    ) -> dict[str, object]:
        mode = ride.route.mode
        scenario_ids = {
            "bus": ("ordinary_pub", "aircon_pub"),
            "jeepney": ("traditional_puj", "modern_electric_puj"),
        }.get(mode)
        if scenario_ids is None:
            return _unavailable_fare_range(ride, self, quote)
        configured_class = getattr(ride.route, "fare_class", None)
        if configured_class is not None:
            if configured_class not in scenario_ids:
                return _unavailable_fare_range(
                    ride,
                    self,
                    quote,
                    extra_reasons=["unsupported_vehicle_classification"],
                )
            scenario_ids = (configured_class,)

        estimate_policy = getattr(self, "_road_fare_range_estimation", {})
        if (
            estimate_policy.get("status") != "provisional"
            or estimate_policy.get("fractional_distance_method")
            != "whole_kilometer_scenario_bracket"
        ):
            return _unavailable_fare_range(
                ride,
                self,
                quote,
                extra_reasons=["provisional_range_policy_not_configured"],
            )

        route_text = " ".join(
            str(getattr(ride.route, field, ""))
            for field in ("id", "short_name", "long_name")
        ).casefold()
        excluded_markers = (
            "p2p",
            "point-to-point",
            "point to point",
            "edsa carousel",
            "provincial",
            "uv express",
            "airport bus",
            "premium bus",
        )
        matched_exclusion = next(
            (marker for marker in excluded_markers if marker in route_text),
            None,
        )
        if matched_exclusion is not None:
            return _unavailable_fare_range(
                ride,
                self,
                quote,
                extra_reasons=["known_different_tariff_service"],
                note_override=(
                    "Unavailable: route metadata identifies a service with a "
                    "different or unverified tariff "
                    f"({matched_exclusion})."
                ),
            )

        fare_categories = getattr(self, "_fare_categories", {})
        candidate_rules = [
            (
                scenario_id,
                fare_categories.get(scenario_id)
                if isinstance(fare_categories, dict)
                else None,
            )
            for scenario_id in scenario_ids
        ]
        if any(not isinstance(rule, dict) for _, rule in candidate_rules):
            return _unavailable_fare_range(
                ride,
                self,
                quote,
                extra_reasons=["candidate_fare_rule_missing"],
            )

        distance = self._road_distance_provider.distance_for_ride(ride)
        if (
            distance.meters is None
            or isinstance(distance.meters, bool)
            or not isinstance(distance.meters, (int, float))
            or not math.isfinite(distance.meters)
            or distance.meters <= 0
        ):
            return _unavailable_fare_range(
                ride,
                self,
                quote,
                distance_source=distance.source,
                distance_status=distance.status,
                extra_reasons=["distance_unavailable_or_invalid"],
            )

        distance_km = Decimal(str(distance.meters)) / Decimal(1000)
        lower_scenario_km = max(
            1,
            int(distance_km.to_integral_value(rounding=ROUND_FLOOR)),
        )
        upper_scenario_km = max(
            lower_scenario_km,
            int(distance_km.to_integral_value(rounding=ROUND_CEILING)),
        )
        scenario_results: list[dict[str, object]] = []
        for scenario_id, rule_value in candidate_rules:
            if not isinstance(rule_value, dict):
                continue
            lower_quote = self.quote_distance(
                scenario_id,
                lower_scenario_km,
            )
            upper_quote = self.quote_distance(
                scenario_id,
                upper_scenario_km,
            )
            if lower_quote is None or upper_quote is None:
                return _unavailable_fare_range(
                    ride,
                    self,
                    quote,
                    distance_source=distance.source,
                    distance_status=distance.status,
                    extra_reasons=[
                        "candidate_fare_rule_does_not_cover_distance"
                    ],
                )
            source = rule_value.get("source_document")
            effective_date = rule_value.get("effective_date")
            scenario_results.append(
                {
                    "id": scenario_id,
                    "source_document": (
                        source if isinstance(source, str) else None
                    ),
                    "effective_date": (
                        effective_date
                        if isinstance(effective_date, str)
                        else None
                    ),
                    "applicable_area": (
                        "Metro Manila"
                        if mode == "bus"
                        and isinstance(source, str)
                        and "Metro Manila" in source
                        else (
                            "not stated in supplied source"
                            if mode == "jeepney"
                            else "not established"
                        )
                    ),
                    "verification_status": rule_value.get(
                        "verification_status"
                    ),
                    "lower_distance_scenario_km": lower_scenario_km,
                    "upper_distance_scenario_km": upper_scenario_km,
                    "regular_minimum": lower_quote["regular"],
                    "regular_maximum": upper_quote["regular"],
                    "discounted_fares": {
                        passenger: {
                            "minimum": lower_quote[passenger],
                            "maximum": upper_quote[passenger],
                        }
                        for passenger in ("student", "senior", "pwd")
                    },
                }
            )

        if len(scenario_results) != len(scenario_ids):
            return _unavailable_fare_range(
                ride,
                self,
                quote,
                distance_source=distance.source,
                distance_status=distance.status,
                extra_reasons=["candidate_fare_rule_missing"],
            )

        regular_minimum = min(
            float(scenario["regular_minimum"])
            for scenario in scenario_results
        )
        regular_maximum = max(
            float(scenario["regular_maximum"])
            for scenario in scenario_results
        )
        discounted_ranges = {
            passenger: {
                "minimum": min(
                    float(
                        scenario["discounted_fares"][passenger]["minimum"]
                    )
                    for scenario in scenario_results
                ),
                "maximum": max(
                    float(
                        scenario["discounted_fares"][passenger]["maximum"]
                    )
                    for scenario in scenario_results
                ),
            }
            for passenger in ("student", "senior", "pwd")
        }
        policy_note = estimate_policy.get("description")
        assumptions = [
            "Vehicle class is unknown; the range spans every configured "
            "candidate schedule for this broad mode.",
            (
                "Bus eligibility is assumed for ordinary/air-conditioned "
                "PUB candidate schedules; the historical feed does not "
                "verify city-bus eligibility."
                if mode == "bus"
                else "Jeepney eligibility is assumed for traditional and "
                "modern/electric PUJ candidate schedules."
            ),
        ]
        return {
            "currency": "PHP",
            "minimum": regular_minimum,
            "maximum": regular_maximum,
            "status": "provisional",
            "availability_reasons": [],
            "fare_basis": {
                "passenger": "regular",
                "discounts_included": False,
                "method": "configured_candidate_schedule_scenarios",
                "scenario_schedules": scenario_results,
                "discounted_ranges": discounted_ranges,
            },
            "distance_source": distance.source,
            "distance_status": distance.status,
            "fractional_distance_method": estimate_policy[
                "fractional_distance_method"
            ],
            "assumptions": assumptions,
            "note": " ".join(
                part
                for part in (
                    "Provisional estimated range only; not guaranteed to "
                    "contain the actual fare.",
                    str(policy_note) if policy_note else "",
                    self._distance_source_note(distance.source),
                    "Fare schedule verification status is preserved per "
                    "candidate and has not been upgraded.",
                )
                if part
            ),
        }

    def quote(self, ride: Ride) -> dict[str, object] | None:
        if ride.route.mode in ("lrt1", "lrt2"):
            rule = self._modes.get(ride.route.mode)
            if not isinstance(rule, dict) or rule.get("verified") is not True:
                return None
            return self._station_quote(rule, ride)
        fare_class = ride.route.fare_class
        if fare_class not in ROUTING_FARE_CLASSES_BY_MODE.get(
            ride.route.mode, frozenset()
        ):
            return self._unavailable_road_quote(
                "unavailable_unknown_vehicle_classification",
                "Fare unavailable: vehicle classification is unknown or unsupported.",
            )
        distance = self._road_distance_provider.distance_for_ride(ride)
        if distance.meters is None:
            return self._unavailable_road_quote(
                "unavailable_distance",
                f"Fare unavailable: road distance is unavailable ({distance.status}).",
                distance_source=distance.source,
                distance_status=distance.status,
            )
        distance_km = Decimal(str(distance.meters)) / Decimal(1000)
        quote = self.quote_distance(fare_class, distance_km)
        if quote is None:
            fractional_kilometer = (
                distance_km != distance_km.to_integral_value()
            )
            note = (
                "Fare unavailable: existing fare rules do not define "
                "fractional-kilometre charging."
                if fractional_kilometer
                else "Fare unavailable: the applicable fare rule or distance is invalid."
            )
            note += " " + self._distance_source_note(distance.source)
            return self._unavailable_road_quote(
                "unavailable_fractional_kilometer_rule"
                if fractional_kilometer
                else "unavailable_fare_rule",
                note,
                distance_source=distance.source,
                distance_status=distance.status,
            )
        quote.update(
            {
                "distance_source": distance.source,
                "distance_status": distance.status,
                "fare_status": "available",
                "distance_note": (
                    self._distance_source_note(distance.source)
                ),
            }
        )
        return quote

    @staticmethod
    def _distance_source_note(source: str) -> str:
        if source == "historical_gtfs_shape":
            return (
                "Distance follows historical GTFS shape geometry; it does "
                "not verify current operated roads or service."
            )
        return (
            "OSRM driving distance is an approximation and may differ from "
            "the actual bus or jeepney route."
        )

    @staticmethod
    def _unavailable_road_quote(
        fare_status: str,
        note: str,
        *,
        distance_source: str = "unavailable",
        distance_status: str = "not_calculated",
    ) -> dict[str, object]:
        return {
            "regular": None,
            "student": None,
            "senior": None,
            "pwd": None,
            "distance_source": distance_source,
            "distance_status": distance_status,
            "fare_status": fare_status,
            "distance_note": note,
        }

    def quote_distance(
        self, fare_class: str | None, distance_km: object
    ) -> dict[str, object] | None:
        if (
            not isinstance(fare_class, str)
            or fare_class not in ROUTING_FARE_CLASS_IDS
        ):
            return None
        if isinstance(distance_km, bool) or not isinstance(
            distance_km, (int, float, Decimal)
        ):
            return None
        rule = self._fare_categories.get(fare_class)
        if not isinstance(rule, dict):
            return None
        try:
            distance = Decimal(str(distance_km))
        except (InvalidOperation, ValueError):
            return None
        if not distance.is_finite() or distance <= 0:
            return None
        if distance != distance.to_integral_value():
            return None
        whole_km = int(distance)
        maximum_distance = rule.get("maximum_table_distance_km")
        if (
            maximum_distance is not None
            and whole_km > int(maximum_distance)
        ):
            return None

        if rule.get("calculation") != "base_plus_succeeding_km":
            return None
        base = _decimal_or_none(rule.get("base_fare"))
        base_km = rule.get("base_distance_km")
        per_km = _decimal_or_none(rule.get("succeeding_km_rate"))
        discounted_base = _decimal_or_none(rule.get("discounted_base_fare"))
        discounted_per_km = _decimal_or_none(
            rule.get("discounted_succeeding_km_rate")
        )
        increment = _decimal_or_none(rule.get("rounding_increment"))
        if (
            base is None
            or not isinstance(base_km, int)
            or per_km is None
            or discounted_base is None
            or discounted_per_km is None
            or increment is None
            or increment <= 0
        ):
            return None
        extra_km = max(0, whole_km - base_km)
        regular = _round_fare(base + extra_km * per_km, increment)
        discounted = _round_fare(
            discounted_base + extra_km * discounted_per_km, increment
        )
        return {
            "regular": float(regular),
            "student": float(discounted),
            "senior": float(discounted),
            "pwd": float(discounted),
            "source": rule.get("source_document", ""),
            "effective_date": rule.get("effective_date"),
            "note": rule.get("note"),
            "fare_class": fare_class,
            "verification_status": rule.get("verification_status"),
        }

    def _station_quote(
        self, rule: dict[str, object], ride: Ride
    ) -> dict[str, object] | None:
        stations = rule.get("stations")
        feed_names = rule.get("feed_stop_names")
        ticket_types = rule.get("ticket_types")
        default_ticket = rule.get("default_ticket")
        if not isinstance(stations, list) or not isinstance(feed_names, dict):
            return None
        if not isinstance(ticket_types, dict) or not isinstance(default_ticket, str):
            return None
        boarding_name = _station_name(ride.stops[0].name, feed_names)
        alighting_name = _station_name(ride.stops[-1].name, feed_names)
        from_index = _station_index(stations, boarding_name)
        to_index = _station_index(stations, alighting_name)
        ticket = ticket_types.get(default_ticket)
        if from_index < 0 or to_index < 0 or not isinstance(ticket, dict):
            return None
        regular = _matrix_fare(ticket.get("regular"), from_index, to_index)
        discounted = _matrix_fare(ticket.get("discounted"), from_index, to_index)
        if regular is None or discounted is None:
            return None

        temporary = rule.get("temporary_discount")
        all_passengers_discounted = (
            isinstance(temporary, dict)
            and temporary.get("active") is True
            and temporary.get("regular_uses") == "discounted"
        )
        regular_result = discounted if all_passengers_discounted else regular
        eligible = regular_result if all_passengers_discounted else discounted
        effective = (
            temporary.get("effective")
            if all_passengers_discounted
            else rule.get("regular_effective") or rule.get("effective")
        )
        source = rule.get("source", "")
        if all_passengers_discounted and isinstance(temporary.get("source"), str):
            source = f"{source} {temporary['source']}"
        note_parts = [
            note.strip()
            for note in (rule.get("note"), rule.get("signage_note"))
            if isinstance(note, str) and note.strip()
        ]
        return {
            "regular": regular_result,
            "student": eligible,
            "senior": eligible,
            "pwd": eligible,
            "source": source,
            "effective_date": effective,
            "note": " ".join(note_parts) or None,
        }


def _ride_response(
    ride: Ride,
    departure_time: datetime | None = None,
    calendars: dict[str, ServiceCalendar] | None = None,
) -> dict[str, object]:
    estimate = (
        ride.estimate(
            departure_time,
            calendars or {},
            allow_unconfirmed_late_night_road=True,
        )
        if departure_time is not None
        else None
    )
    service_status = None
    if (
        departure_time is not None
        and ride.route.mode in ("bus", "jeepney")
        and (departure_time.hour >= 23 or departure_time.hour < 5)
        and ride.estimate(departure_time, calendars or {}) is None
        and estimate is not None
    ):
        service_status = "late_night_unconfirmed"
    return {
        "route_id": ride.route.id,
        "route_name": ride.route.short_name,
        "route_long_name": ride.route.long_name,
        "mode": ride.route.mode,
        "fare_class": ride.route.fare_class,
        "boarding_stop": _stop_response(ride.stops[0]),
        "alighting_stop": _stop_response(ride.stops[-1]),
        "stops": [_stop_response(stop) for stop in ride.stops],
        "stop_count": len(ride.stops) - 1,
        "estimated_minutes": estimate[0] if estimate is not None else None,
        "wait_minutes": (
            None
            if service_status == "late_night_unconfirmed"
            else (
                estimate[1]
                if estimate is not None and estimate[0] is not None
                else None
            )
        ),
        "service_status": service_status,
        "geometry": (
            [
                {"latitude": latitude, "longitude": longitude}
                for latitude, longitude in ride.geometry
            ]
            if ride.geometry_source == "gtfs_shape"
            else None
        ),
        "geometry_source": ride.geometry_source,
    }


def _stop_response(stop: Stop) -> dict[str, object]:
    return {
        "id": stop.id,
        "name": stop.name,
        "latitude": stop.latitude,
        "longitude": stop.longitude,
    }


def haversine_meters(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    lat1_rad, lat2_rad = math.radians(lat1), math.radians(lat2)
    lat_delta = lat2_rad - lat1_rad
    lon_delta = math.radians(lon2 - lon1)
    a = (
        math.sin(lat_delta / 2) ** 2
        + math.cos(lat1_rad) * math.cos(lat2_rad) * math.sin(lon_delta / 2) ** 2
    )
    return 2 * 6371000 * math.asin(math.sqrt(min(1.0, a)))


def _osrm_route_distance(
    payload: object,
    coordinates: tuple[tuple[float, float], ...],
) -> float:
    if not isinstance(payload, dict) or payload.get("code") != "Ok":
        raise _DistanceUnavailable("invalid_response")
    routes = payload.get("routes")
    waypoints = payload.get("waypoints")
    if (
        not isinstance(routes, list)
        or not routes
        or not isinstance(routes[0], dict)
        or not isinstance(waypoints, list)
        or len(waypoints) != len(coordinates)
    ):
        raise _DistanceUnavailable("invalid_response")
    distance = routes[0].get("distance")
    if (
        isinstance(distance, bool)
        or not isinstance(distance, (int, float))
        or not math.isfinite(distance)
        or distance <= 0
    ):
        raise _DistanceUnavailable("invalid_distance")
    for (longitude, latitude), waypoint in zip(coordinates, waypoints):
        if not isinstance(waypoint, dict):
            raise _DistanceUnavailable("invalid_response")
        location = waypoint.get("location")
        if (
            not isinstance(location, list)
            or len(location) != 2
            or any(
                isinstance(value, bool)
                or not isinstance(value, (int, float))
                or not math.isfinite(value)
                for value in location
            )
        ):
            raise _DistanceUnavailable("invalid_response")
        snapped_longitude, snapped_latitude = location
        if (
            not -180 <= snapped_longitude <= 180
            or not -90 <= snapped_latitude <= 90
        ):
            raise _DistanceUnavailable("invalid_response")
        snap_distance = haversine_meters(
            latitude,
            longitude,
            snapped_latitude,
            snapped_longitude,
        )
        if snap_distance > MAX_SHAPE_STOP_DISTANCE_METERS:
            raise _DistanceUnavailable("waypoint_snap_too_far")
    return float(distance)


def _decimal_or_none(value: object) -> Decimal | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        return Decimal(str(value))
    except (InvalidOperation, ValueError):
        return None


def _round_fare(value: Decimal, increment: Decimal) -> Decimal:
    return (
        (value / increment).quantize(Decimal("1"), rounding=ROUND_HALF_UP)
        * increment
    )


def _station_name(stop_name: str, feed_names: dict[str, object]) -> str:
    direct = feed_names.get(stop_name)
    if isinstance(direct, str):
        return direct
    return stop_name.replace(" LRT", "")


def _station_index(stations: list[object], name: str) -> int:
    normalized = name.casefold()
    for index, station in enumerate(stations):
        if isinstance(station, str) and station.casefold() == normalized:
            return index
    return -1


def _matrix_fare(matrix: object, row: int, column: int) -> float | None:
    if not isinstance(matrix, list) or row >= len(matrix):
        return None
    fare_row = matrix[row]
    if not isinstance(fare_row, list) or column >= len(fare_row):
        return None
    value = fare_row[column]
    return float(value) if isinstance(value, (int, float)) else None


def _read_csv(path: Path) -> list[dict[str, str]]:
    try:
        with path.open(encoding="utf-8-sig", newline="") as source:
            reader = csv.DictReader(source)
            if reader.fieldnames is None:
                raise ValueError(f"Required transit data is empty: {path}")
            if len(set(reader.fieldnames)) != len(reader.fieldnames):
                raise ValueError(f"Transit data has duplicate columns: {path}")
            return list(reader)
    except OSError as error:
        raise RuntimeError(f"Could not read required transit data: {path}") from error


def _read_csv_text(contents: str, filename: str) -> list[dict[str, str]]:
    reader = csv.DictReader(StringIO(contents))
    if reader.fieldnames is None:
        raise ValueError(f"{filename} is empty.")
    if len(set(reader.fieldnames)) != len(reader.fieldnames):
        raise ValueError(f"{filename} contains duplicate column names.")
    return list(reader)


def _required(row: dict[str, str], field: str, filename: str) -> str:
    value = row.get(field, "").strip()
    if not value:
        raise ValueError(f"{filename} has a missing {field} value.")
    return value


def _load_stops(path: Path) -> dict[str, Stop]:
    return _load_stops_from_rows(_read_csv(path), path.name)


def _load_stops_from_rows(
    rows: list[dict[str, str]], filename: str = "stops.txt"
) -> dict[str, Stop]:
    result: dict[str, Stop] = {}
    for row in rows:
        stop_id = _required(row, "stop_id", filename)
        try:
            latitude = float(_required(row, "stop_lat", filename))
            longitude = float(_required(row, "stop_lon", filename))
        except ValueError as error:
            raise ValueError(f"{filename} has invalid coordinates.") from error
        if not -90 <= latitude <= 90 or not -180 <= longitude <= 180:
            raise ValueError(f"{filename} has out-of-range coordinates.")
        if stop_id in result:
            raise ValueError(f"{filename} has duplicate stop_id {stop_id}.")
        result[stop_id] = Stop(stop_id, _required(row, "stop_name", filename), latitude, longitude)
    return result


def _load_route_modes(path: Path) -> dict[str, RouteModeMetadata]:
    return _load_route_modes_from_rows(_read_csv(path), path.name)


def _load_route_modes_from_rows(
    rows: list[dict[str, str]], filename: str = "route_modes.csv"
) -> dict[str, RouteModeMetadata]:
    modes: dict[str, RouteModeMetadata] = {}
    mode_by_name: dict[str, TransitMode] = {
        "lrt1": "lrt1",
        "lrt2": "lrt2",
        "bus": "bus",
        "jeepney": "jeepney",
    }
    for row in rows:
        route_id = _required(row, "route_id", filename)
        mode = mode_by_name.get(_required(row, "mode", filename))
        if mode is None:
            raise ValueError(f"{filename} has unsupported mode.")
        fare_class = (row.get("fare_class") or "").strip() or None
        if fare_class is not None and fare_class not in ROUTING_FARE_CLASS_IDS:
            raise ValueError(f"{filename} has unsupported fare_class.")
        if (
            fare_class is not None
            and fare_class
            not in ROUTING_FARE_CLASSES_BY_MODE.get(mode, frozenset())
        ):
            raise ValueError(
                f"{filename} has a fare_class incompatible with its mode."
            )
        if route_id in modes:
            raise ValueError(f"{filename} has duplicate route_id {route_id}.")
        modes[route_id] = RouteModeMetadata(mode, fare_class)
    return modes


def _load_routes(
    path: Path, route_modes: dict[str, RouteModeMetadata]
) -> dict[str, Route]:
    return _load_routes_from_rows(_read_csv(path), route_modes, path.name)


def _load_routes_from_rows(
    rows: list[dict[str, str]],
    route_modes: dict[str, RouteModeMetadata],
    filename: str = "routes.txt",
) -> dict[str, Route]:
    result: dict[str, Route] = {}
    for row in rows:
        route_id = _required(row, "route_id", filename)
        metadata = route_modes.get(route_id)
        if metadata is None:
            raise ValueError(f"No route mode is defined for {route_id}.")
        if route_id in result:
            raise ValueError(f"{filename} has duplicate route_id {route_id}.")
        result[route_id] = Route(
            route_id,
            _required(row, "route_short_name", filename),
            row.get("route_long_name", "").strip(),
            metadata.mode,
            metadata.fare_class,
        )
    return result


def _load_trips(path: Path, routes: dict[str, Route]) -> dict[str, str]:
    return _load_trips_from_rows(_read_csv(path), routes, path.name)


def _load_trips_from_rows(
    rows: list[dict[str, str]], routes: dict[str, Route], filename: str = "trips.txt"
) -> dict[str, str]:
    result: dict[str, str] = {}
    for row in rows:
        trip_id = _required(row, "trip_id", filename)
        route_id = _required(row, "route_id", filename)
        if route_id not in routes:
            raise ValueError(f"Trip {trip_id} references unknown route {route_id}.")
        if trip_id in result:
            raise ValueError(f"{filename} has duplicate trip_id {trip_id}.")
        result[trip_id] = route_id
    return result


def _load_trip_shapes_from_rows(
    rows: list[dict[str, str]],
) -> dict[str, str]:
    return {
        trip_id: shape_id
        for row in rows
        if (trip_id := row.get("trip_id", "").strip())
        and (shape_id := row.get("shape_id", "").strip())
    }

def _load_trip_services_from_rows(rows: list[dict[str, str]]) -> dict[str, str]:
    return {
        trip_id: service_id
        for row in rows
        if (trip_id := row.get("trip_id", "").strip())
        and (service_id := row.get("service_id", "").strip())
    }


def _validate_trip_services(
    trip_services: dict[str, str],
    calendars: dict[str, ServiceCalendar],
) -> None:
    if not calendars:
        return
    unknown_services = set(trip_services.values()).difference(calendars)
    if unknown_services:
        raise ValueError(
            "trips.txt references service IDs missing from calendar.txt: "
            + ", ".join(sorted(unknown_services))
        )


def _load_shapes(path: Path) -> dict[str, tuple[tuple[float, float], ...]]:
    return _load_shapes_from_rows(_read_csv(path), path.name)


def _load_shapes_from_rows(
    rows: list[dict[str, str]], filename: str = "shapes.txt"
) -> dict[str, tuple[tuple[float, float], ...]]:
    points: dict[str, list[tuple[int, float, float]]] = defaultdict(list)
    invalid_shape_ids: set[str] = set()
    for row in rows:
        shape_id = _required(row, "shape_id", filename)
        try:
            sequence = int(_required(row, "shape_pt_sequence", filename))
            latitude = float(_required(row, "shape_pt_lat", filename))
            longitude = float(_required(row, "shape_pt_lon", filename))
        except ValueError:
            invalid_shape_ids.add(shape_id)
            continue
        if (
            not math.isfinite(latitude)
            or not math.isfinite(longitude)
            or not -90 <= latitude <= 90
            or not -180 <= longitude <= 180
        ):
            invalid_shape_ids.add(shape_id)
            continue
        points[shape_id].append((sequence, latitude, longitude))
    return {
        shape_id: tuple(
            (latitude, longitude)
            for _, latitude, longitude in sorted(shape_points)
        )
        for shape_id, shape_points in points.items()
        if shape_id not in invalid_shape_ids
        and len(shape_points) >= 2
        and len({sequence for sequence, _, _ in shape_points})
        == len(shape_points)
    }

def _load_calendars(path: Path) -> dict[str, ServiceCalendar]:
    return _load_calendars_from_rows(_read_csv(path), path.name)


def _load_calendars_from_rows(
    rows: list[dict[str, str]], filename: str = "calendar.txt"
) -> dict[str, ServiceCalendar]:
    day_names = (
        "monday",
        "tuesday",
        "wednesday",
        "thursday",
        "friday",
        "saturday",
        "sunday",
    )
    calendars: dict[str, ServiceCalendar] = {}
    for row in rows:
        service_id = _required(row, "service_id", filename)
        if service_id in calendars:
            raise ValueError(f"{filename} has duplicate service_id {service_id}.")
        try:
            weekdays = frozenset(
                index
                for index, day in enumerate(day_names)
                if _required(row, day, filename) == "1"
            )
            if any(_required(row, day, filename) not in {"0", "1"} for day in day_names):
                raise ValueError
            start_date = datetime.strptime(
                _required(row, "start_date", filename), "%Y%m%d"
            ).date()
            end_date = datetime.strptime(
                _required(row, "end_date", filename), "%Y%m%d"
            ).date()
        except ValueError as error:
            raise ValueError(f"{filename} has an invalid service calendar.") from error
        if end_date < start_date:
            raise ValueError(f"{filename} has an invalid date range.")
        calendars[service_id] = ServiceCalendar(weekdays, start_date, end_date)
    return calendars


def _load_frequencies(
    path: Path, trips: dict[str, str]
) -> dict[str, tuple[FrequencyWindow, ...]]:
    return _load_frequencies_from_rows(_read_csv(path), trips, path.name)


def _load_frequencies_from_rows(
    rows: list[dict[str, str]],
    trips: dict[str, str],
    filename: str = "frequencies.txt",
) -> dict[str, tuple[FrequencyWindow, ...]]:
    windows: dict[str, list[FrequencyWindow]] = defaultdict(list)
    for row in rows:
        trip_id = _required(row, "trip_id", filename)
        if trip_id not in trips:
            raise ValueError(f"{filename} references unknown trip {trip_id}.")
        try:
            start = _service_seconds(_required(row, "start_time", filename))
            end = _service_seconds(_required(row, "end_time", filename))
            headway = int(_required(row, "headway_secs", filename))
        except ValueError as error:
            raise ValueError(f"{filename} has an invalid frequency.") from error
        if start >= end or headway <= 0:
            raise ValueError(f"{filename} has an invalid frequency.")
        windows[trip_id].append(FrequencyWindow(start, end, headway))
    return {trip_id: tuple(values) for trip_id, values in windows.items()}


def _load_stop_times(
    path: Path, trips: dict[str, str], stops: dict[str, Stop]
) -> dict[str, list[tuple[int, str, int | None, int | None]]]:
    return _load_stop_times_from_rows(_read_csv(path), trips, stops, path.name)


def _load_stop_times_from_rows(
    rows: list[dict[str, str]],
    trips: dict[str, str],
    stops: dict[str, Stop],
    filename: str = "stop_times.txt",
) -> dict[str, list[tuple[int, str, int | None, int | None]]]:
    result: dict[str, list[tuple[int, str, int | None, int | None]]] = defaultdict(list)
    for row in rows:
        trip_id = _required(row, "trip_id", filename)
        stop_id = _required(row, "stop_id", filename)
        if trip_id not in trips:
            raise ValueError(f"Stop time references unknown trip {trip_id}.")
        if stop_id not in stops:
            raise ValueError(f"Trip {trip_id} references unknown stop {stop_id}.")
        try:
            sequence = int(_required(row, "stop_sequence", filename))
            arrival_text = row.get("arrival_time", "").strip()
            departure_text = row.get("departure_time", "").strip()
            arrival = _service_seconds(arrival_text) if arrival_text else None
            departure = _service_seconds(departure_text) if departure_text else None
        except ValueError as error:
            raise ValueError(f"{filename} has invalid time or stop_sequence.") from error
        result[trip_id].append((sequence, stop_id, arrival, departure))
    for trip_id, trip_stop_times in result.items():
        sequences = [sequence for sequence, _, _, _ in trip_stop_times]
        if len(sequences) != len(set(sequences)):
            raise ValueError(
                f'{filename} has duplicate stop_sequence values for trip {trip_id}.'
            )
    return result


def _service_seconds(value: str) -> int:
    parts = value.split(":")
    if len(parts) != 3:
        raise ValueError("Invalid GTFS time.")
    hours, minutes, seconds = (int(part) for part in parts)
    if hours < 0 or not 0 <= minutes < 60 or not 0 <= seconds < 60:
        raise ValueError("Invalid GTFS time.")
    return hours * 3600 + minutes * 60 + seconds


def _build_rides(
    stops: dict[str, Stop],
    routes: dict[str, Route],
    trips: dict[str, str],
    stop_times: dict[str, list[tuple[int, str, int | None, int | None]]],
    trip_shapes: dict[str, str] | None = None,
    shapes: dict[str, tuple[tuple[float, float], ...]] | None = None,
    trip_services: dict[str, str] | None = None,
    trip_frequencies: dict[str, tuple[FrequencyWindow, ...]] | None = None,
) -> dict[str, list[Ride]]:
    trip_shapes = trip_shapes or {}
    shapes = shapes or {}
    trip_services = trip_services or {}
    trip_frequencies = trip_frequencies or {}
    patterns: dict[tuple[str, tuple[str, ...]], list[str]] = defaultdict(list)
    for trip_id, trip_stop_times in stop_times.items():
        ordered_ids = tuple(stop_id for _, stop_id, _, _ in sorted(trip_stop_times))
        if len(ordered_ids) > 1:
            pattern_key = (trips[trip_id], ordered_ids)
            patterns[pattern_key].append(trip_id)

    rides_by_origin: dict[str, list[Ride]] = defaultdict(list)
    seen_segments: set[tuple[str, tuple[str, ...]]] = set()
    segment_shapes: dict[
        tuple[str, tuple[str, ...]], tuple[tuple[float, float], ...]
    ] = {}
    segment_positions: dict[tuple[str, tuple[str, ...]], int] = {}
    for (route_id, pattern), trip_ids in patterns.items():
        route = routes[route_id]
        pattern_shape_ids = {trip_shapes.get(trip_id) for trip_id in trip_ids}
        for start in range(len(pattern) - 1):
            for end in range(start + 1, len(pattern)):
                stop_ids = pattern[start : end + 1]
                segment_key = (route_id, stop_ids)
                ride_stops = tuple(stops[stop_id] for stop_id in stop_ids)
                shape_geometry = ()
                if len(pattern_shape_ids) == 1 and None not in pattern_shape_ids:
                    shape_id = next(iter(pattern_shape_ids))
                    shape = shapes.get(shape_id)
                    if shape is not None:
                        shape_geometry = _slice_shape(shape, ride_stops)
                if segment_key in seen_segments:
                    previous_shape = segment_shapes[segment_key]
                    if (
                        not previous_shape
                        or not shape_geometry
                        or previous_shape != shape_geometry
                    ):
                        origin_rides = rides_by_origin[stop_ids[0]]
                        position = segment_positions[segment_key]
                        previous_ride = origin_rides[position]
                        origin_rides[position] = Ride(
                            previous_ride.route,
                            previous_ride.stops,
                            (),
                            "unavailable",
                            previous_ride.schedules,
                        )
                        segment_shapes[segment_key] = ()
                    continue
                seen_segments.add(segment_key)
                segment_shapes[segment_key] = shape_geometry
                schedules = []
                for trip_id in trip_ids:
                    ordered_times = sorted(stop_times[trip_id])
                    start_time = ordered_times[start]
                    end_time = ordered_times[end]
                    departure_seconds = start_time[3]
                    arrival_seconds = end_time[2]
                    first_departure = ordered_times[0][3]
                    frequency_offset = (
                        departure_seconds - first_departure
                        if departure_seconds is not None
                        and first_departure is not None
                        else 0
                    )
                    frequencies = tuple(
                        FrequencyWindow(
                            window.start_seconds + frequency_offset,
                            window.end_seconds + frequency_offset,
                            window.headway_seconds,
                        )
                        for window in trip_frequencies.get(trip_id, ())
                    )
                    duration_minutes = None
                    if departure_seconds is not None and arrival_seconds is not None:
                        duration_seconds = arrival_seconds - departure_seconds
                        if duration_seconds > 0:
                            duration_minutes = max(
                                1, math.floor(duration_seconds / 60 + 0.5)
                            )
                    schedules.append(
                        RideSchedule(
                            trip_services.get(trip_id),
                            departure_seconds,
                            duration_minutes,
                            frequencies,
                        )
                    )
                segment_positions[segment_key] = len(rides_by_origin[stop_ids[0]])
                rides_by_origin[stop_ids[0]].append(
                    Ride(
                        route,
                        ride_stops,
                        shape_geometry,
                        "gtfs_shape" if shape_geometry else "unavailable",
                        tuple(schedules),
                    )
                )
    return dict(rides_by_origin)


def _slice_shape(
    shape: tuple[tuple[float, float], ...],
    ride_stops: tuple[Stop, ...],
) -> tuple[tuple[float, float], ...]:
    if len(shape) < 2 or len(ride_stops) < 2:
        return ()
    if any(
        haversine_meters(first[0], first[1], second[0], second[1])
        > MAX_SHAPE_SEGMENT_DISTANCE_METERS
        for first, second in zip(shape, shape[1:])
    ):
        return ()

    def unique_ordered_matches(
        candidate_shape: tuple[tuple[float, float], ...],
    ) -> tuple[int, ...] | None:
        candidates: list[list[int]] = []
        for stop in ride_stops:
            matches = [
                index
                for index, (latitude, longitude) in enumerate(candidate_shape)
                if haversine_meters(
                    stop.latitude,
                    stop.longitude,
                    latitude,
                    longitude,
                )
                <= MAX_SHAPE_STOP_DISTANCE_METERS
            ]
            if not matches:
                return None
            candidates.append(matches)

        counts_by_step: list[dict[int, int]] = [
            {index: 1 for index in candidates[0]}
        ]
        parents_by_step: list[dict[int, int | None]] = [
            {index: None for index in candidates[0]}
        ]
        for stop_candidates in candidates[1:]:
            previous_counts = counts_by_step[-1]
            previous_indexes = sorted(previous_counts)
            prefix_counts = [0]
            for index in previous_indexes:
                prefix_counts.append(
                    min(2, prefix_counts[-1] + previous_counts[index])
                )
            step_counts: dict[int, int] = {}
            step_parents: dict[int, int | None] = {}
            for index in stop_candidates:
                prefix_index = bisect_left(previous_indexes, index)
                path_count = prefix_counts[prefix_index]
                if path_count == 0:
                    continue
                step_counts[index] = path_count
                if path_count == 1:
                    step_parents[index] = next(
                        previous
                        for previous in previous_indexes[:prefix_index]
                        if previous_counts[previous] == 1
                    )
                else:
                    step_parents[index] = None
            if not step_counts:
                return None
            counts_by_step.append(step_counts)
            parents_by_step.append(step_parents)

        final_counts = counts_by_step[-1]
        if sum(final_counts.values()) != 1:
            return None
        current = next(index for index, count in final_counts.items() if count == 1)
        matches = [current]
        for step in range(len(parents_by_step) - 1, 0, -1):
            parent = parents_by_step[step][current]
            if parent is None:
                return None
            current = parent
            matches.append(current)
        return tuple(reversed(matches))

    candidates_by_direction = []
    for candidate_shape in (shape, tuple(reversed(shape))):
        matched = unique_ordered_matches(candidate_shape)
        if matched is not None:
            candidates_by_direction.append((candidate_shape, matched))
    if len(candidates_by_direction) != 1:
        return ()
    candidate_shape, matched = candidates_by_direction[0]
    return candidate_shape[matched[0] : matched[-1] + 1]


def _cors_origins(environment: str) -> tuple[str, ...]:
    configured = os.getenv("QUICKROUTE_CORS_ORIGINS")
    if configured is None:
        if environment == "development":
            origins = (
                LOCAL_WEB_DEV_ORIGIN,
                "http://127.0.0.1:7357",
                "http://localhost:55500",
                "http://127.0.0.1:55500",
            )
        else:
            origins = ()
    else:
        origins = tuple(origin.strip() for origin in configured.split(",") if origin.strip())

    normalized: list[str] = []
    for origin in origins:
        parsed = urlsplit(origin)
        try:
            valid_port = parsed.port is None or 1 <= parsed.port <= 65535
        except ValueError:
            valid_port = False
        if (
            origin == "*"
            or parsed.scheme not in {"http", "https"}
            or parsed.hostname is None
            or parsed.username is not None
            or parsed.password is not None
            or parsed.path
            or parsed.query
            or parsed.fragment
            or not valid_port
            or origin != f"{parsed.scheme}://{parsed.netloc}"
            or (
                environment == "production"
                and parsed.scheme != "https"
                and origin != LOCAL_WEB_DEV_ORIGIN
            )
        ):
            raise ValueError(f"Invalid CORS origin: {origin!r}.")
        if origin not in normalized:
            normalized.append(origin)
    return tuple(normalized)


def create_server(
    data: TransitData | None = None,
    fare_calculator: FareCalculator | None = None,
) -> ThreadingHTTPServer:
    environment = os.getenv("QUICKROUTE_ENV", "development").strip().lower()
    if environment not in {"development", "production"}:
        raise ValueError("QUICKROUTE_ENV must be development or production.")
    allowed_origins = _cors_origins(environment)
    max_snap_distance_meters = _max_snap_distance_meters()
    transit_data = data or TransitData.load()
    fare_calculator = fare_calculator or FareCalculator()

    class Handler(BaseHTTPRequestHandler):
        server_version = "QuickRouteBackend/1.0"

        def log_message(self, format: str, *args: object) -> None:
            return

        def _cors_headers(self) -> dict[str, str]:
            origin = self.headers.get("Origin")
            if origin not in allowed_origins:
                return {}
            return {
                "Access-Control-Allow-Origin": origin,
                "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
                "Access-Control-Allow-Headers": "Content-Type",
            }

        def _send_json(self, status: int, payload: object) -> None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            if status == 204:
                body = b""
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            for key, value in self._cors_headers().items():
                self.send_header(key, value)
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        def do_OPTIONS(self) -> None:
            if urlsplit(self.path).path == "/plan":
                self._send_json(204, {})
            else:
                self._send_json(404, {"error": {"code": "not_found", "message": "Not found."}})

        def do_GET(self) -> None:
            if urlsplit(self.path).path == "/health":
                self._send_json(200, {"status": "ok"})
            else:
                self._send_json(404, {"error": {"code": "not_found", "message": "Not found."}})

        def do_POST(self) -> None:
            if urlsplit(self.path).path != "/plan":
                self._send_json(404, {"error": {"code": "not_found", "message": "Not found."}})
                return
            try:
                content_length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json(400, {"error": {"code": "invalid_request", "message": "Invalid Content-Length."}})
                return
            if content_length <= 0:
                self._send_json(400, {"error": {"code": "invalid_request", "message": "A JSON request body is required."}})
                return
            if content_length > MAX_REQUEST_BODY_BYTES:
                self._send_json(413, {"error": {"code": "body_too_large", "message": "Request body is too large."}})
                return
            try:
                payload = json.loads(self.rfile.read(content_length).decode("utf-8"))
            except (json.JSONDecodeError, UnicodeDecodeError):
                self._send_json(400, {"error": {"code": "invalid_json", "message": "Request body must contain valid JSON."}})
                return
            if not isinstance(payload, dict):
                self._send_json(400, {"error": {"code": "invalid_request", "message": "JSON request must be an object."}})
                return
            try:
                origin = _coordinate(payload, "origin")
                destination = _coordinate(payload, "destination")
                max_results = payload.get("max_results", 10)
                if isinstance(max_results, bool) or not isinstance(max_results, int):
                    raise ValueError("max_results must be an integer.")
                if not 1 <= max_results <= 10:
                    raise ValueError("max_results must be between 1 and 10.")
                departure_time = _parse_departure_time(payload.get("departure_time"))
            except ValueError as error:
                self._send_json(422, {"error": {"code": "invalid_request", "message": str(error)}})
                return

            (
                origin_stop,
                destination_stop,
                origin_distance,
                destination_distance,
                itineraries,
            ) = transit_data.best_connected_stops(
                origin,
                destination,
                max_results,
                max_snap_distance_meters,
                departure_time,
                fare_calculator,
            )
            if origin_distance > max_snap_distance_meters:
                self._send_json(
                    422,
                    {
                        "error": {
                            "code": "outside_supported_area",
                            "message": (
                                "Origin is outside the supported transit area. "
                                "Choose a location within "
                                f"{max_snap_distance_meters} metres of a GTFS stop."
                            ),
                        }
                    },
                )
                return
            if destination_distance > max_snap_distance_meters:
                self._send_json(
                    422,
                    {
                        "error": {
                            "code": "outside_supported_area",
                            "message": (
                                "Destination is outside the supported transit area. "
                                "Choose a location within "
                                f"{max_snap_distance_meters} metres of a GTFS stop."
                            ),
                        }
                    },
                )
                return
            routes: list[dict[str, object]] = []
            for index, itinerary in enumerate(itineraries, start=1):
                access_walking_distance_meters = int(
                    itinerary["access_walking_distance_meters"]
                )
                egress_walking_distance_meters = int(
                    itinerary["egress_walking_distance_meters"]
                )
                walking_distance_meters = (
                    access_walking_distance_meters
                    + egress_walking_distance_meters
                    + sum(
                        int(walk["distance_meters"])
                        for walk in itinerary.get("transfer_walks", [])
                    )
                )
                itinerary_legs = itinerary["rides"]
                transfer_walks = itinerary.get("transfer_walks", [])
                rides = _rides_from_response(transit_data, itinerary)
                fare_quotes = [fare_calculator.quote(ride) for ride in rides]
                leg_fare_ranges = [
                    fare_calculator.fare_range_for_ride(ride, quote)
                    for ride, quote in zip(rides, fare_quotes)
                ]
                fares_by_passenger = {
                    passenger: _sum_known_fares(fare_quotes, passenger)
                    for passenger in ("regular", "student", "senior", "pwd")
                }
                legs = []
                for leg, quote, fare_range in zip(
                    itinerary_legs,
                    fare_quotes,
                    leg_fare_ranges,
                ):
                    legs.append(
                        {
                            **leg,
                            "fare_quote": {
                                "fares_by_passenger": {
                                    passenger: (
                                        quote.get(passenger)
                                        if quote is not None
                                        else None
                                    )
                                    for passenger in (
                                        "regular",
                                        "student",
                                        "senior",
                                        "pwd",
                                    )
                                },
                                "source": quote.get("source") if quote else None,
                                "effective_date": (
                                    quote.get("effective_date") if quote else None
                                ),
                                "note": quote.get("note") if quote else None,
                                "verification_status": (
                                    quote.get("verification_status")
                                    if quote
                                    else None
                                ),
                                **(
                                    {
                                        key: quote[key]
                                        for key in (
                                            "distance_source",
                                            "distance_status",
                                            "fare_status",
                                            "distance_note",
                                        )
                                        if quote is not None and key in quote
                                    }
                                ),
                                "fare_range": fare_range,
                            },
                        }
                    )
                road_fare_ranges = [
                    fare_range
                    for ride, fare_range in zip(rides, leg_fare_ranges)
                    if ride.route.mode in ("bus", "jeepney")
                ]
                route_fare_range = (
                    _sum_fare_ranges(leg_fare_ranges)
                    if road_fare_ranges
                    else None
                )
                if road_fare_ranges and route_fare_range is None:
                    route_fare_range = {
                        "currency": "PHP",
                        "minimum": None,
                        "maximum": None,
                        "status": "unavailable",
                        "availability_reasons": list(
                            dict.fromkeys(
                                reason
                                for fare_range in leg_fare_ranges
                                for reason in fare_range.get(
                                    "availability_reasons", []
                                )
                            )
                        ),
                        "fare_basis": {
                            "passenger": "regular",
                            "discounts_included": False,
                            "legs": [
                                fare_range["fare_basis"]
                                for fare_range in leg_fare_ranges
                            ],
                        },
                        "distance_source": (
                            leg_fare_ranges[0]["distance_source"]
                            if all(
                                fare_range["distance_source"]
                                == leg_fare_ranges[0]["distance_source"]
                                for fare_range in leg_fare_ranges
                            )
                            else "multiple"
                        ),
                        "distance_status": "unavailable",
                        "note": (
                            "Unavailable: every transit leg must have a "
                            "supported regular-fare range; partial totals are "
                            "not returned."
                        ),
                    }
                elif not road_fare_ranges:
                    route_fare_range = {
                        "currency": "PHP",
                        "minimum": None,
                        "maximum": None,
                        "status": "not_applicable",
                        "fare_basis": {
                            "passenger": "regular",
                            "discounts_included": False,
                        },
                        "distance_source": "not_applicable",
                        "distance_status": "not_required",
                        "note": "This field reports road-mode fare ranges only.",
                    }
                ride_minutes = [
                    leg.get("estimated_minutes")
                    for leg in itinerary_legs
                    if isinstance(leg, dict)
                ]
                estimated_minutes = (
                    math.ceil(access_walking_distance_meters / 75)
                    + math.ceil(egress_walking_distance_meters / 75)
                    + sum(
                        int(walk["estimated_minutes"])
                        for walk in transfer_walks
                    )
                    + sum(
                        int(leg["estimated_minutes"]) + int(leg["wait_minutes"] or 0)
                        for leg in itinerary_legs
                        if isinstance(leg, dict)
                        and isinstance(leg.get("estimated_minutes"), int)
                    )
                    if len(ride_minutes) == len(itinerary_legs)
                    and all(isinstance(value, int) for value in ride_minutes)
                    else None
                )
                routes.append({
                    "id": f"gtfs-{index}",
                    "title": " + ".join(
                        f"{ride.route.mode} {ride.route.short_name}".strip()
                        for ride in rides
                    ),
                    "transfers": itinerary["transfers"],
                    "estimated_minutes": estimated_minutes,
                    "walking_distance_meters": walking_distance_meters,
                    "access_walking_distance_meters": (
                        access_walking_distance_meters
                    ),
                    "egress_walking_distance_meters": (
                        egress_walking_distance_meters
                    ),
                    "transfer_walking_distance_meters": sum(
                        int(walk["distance_meters"])
                        for walk in transfer_walks
                    ),
                    "transfer_walks": transfer_walks,
                    "total_fare": fares_by_passenger["regular"],
                    "fares_by_passenger": fares_by_passenger,
                    "fare_range": route_fare_range,
                    "legs": legs,
                    "data_source": DATA_SOURCE,
                    "feed_vintage": DATA_VINTAGE,
                    "estimate_disclaimer": ESTIMATE_DISCLAIMER,
                })

            self._send_json(200, {
                "routes": routes,
                "origin_stop": _stop_response(origin_stop),
                "destination_stop": _stop_response(destination_stop),
                "data_source": DATA_SOURCE,
                "feed_vintage": DATA_VINTAGE,
                "estimate_disclaimer": ESTIMATE_DISCLAIMER,
            })

    port = int(os.getenv("PORT", "8000"))
    return ThreadingHTTPServer(("0.0.0.0", port), Handler)


def _max_snap_distance_meters() -> int:
    value = os.getenv(
        "QUICKROUTE_MAX_SNAP_DISTANCE_METERS",
        str(DEFAULT_MAX_SNAP_DISTANCE_METERS),
    )
    try:
        distance = int(value)
    except ValueError as error:
        raise ValueError(
            "QUICKROUTE_MAX_SNAP_DISTANCE_METERS must be a positive integer."
        ) from error
    if distance <= 0:
        raise ValueError(
            "QUICKROUTE_MAX_SNAP_DISTANCE_METERS must be a positive integer."
        )
    return distance


def _sum_known_fares(
    quotes: list[dict[str, object] | None], passenger: str
) -> float | None:
    values = [
        quote.get(passenger) if quote is not None else None
        for quote in quotes
    ]
    if not values or any(
        not isinstance(value, (int, float)) or isinstance(value, bool)
        for value in values
    ):
        return None
    return sum(value for value in values if isinstance(value, (int, float)))


def _unavailable_fare_range(
    ride: Ride,
    calculator: FareCalculator,
    quote: dict[str, object] | None,
    *,
    distance_source: str | None = None,
    distance_status: str | None = None,
    extra_reasons: list[str] | None = None,
    note_override: str | None = None,
) -> dict[str, object]:
    is_road_mode = ride.route.mode in ("bus", "jeepney")
    if not is_road_mode:
        return {
            "currency": "PHP",
            "minimum": None,
            "maximum": None,
            "status": "not_applicable",
            "fare_basis": {
                "passenger": "regular",
                "discounts_included": False,
            },
            "distance_source": "not_applicable",
            "distance_status": "not_required",
            "note": "This field reports road-mode fare ranges only.",
        }

    mode = ride.route.mode
    fare_basis = calculator.fare_range_basis(
        mode,
        getattr(ride.route, "fare_class", None),
    )
    if mode == "bus":
        availability_reasons = [
            "route_service_eligibility_unverified",
            "fare_source_current_applicability_unverified",
            "fractional_kilometer_rule_unresolved",
        ]
        note = (
            "Unavailable: this broad bus mode does not verify city-bus "
            "eligibility or establish the applicable fare schedule."
        )
    else:
        availability_reasons = [
            "fare_source_current_applicability_unverified",
            "geographic_scope_unstated",
            "fractional_kilometer_rule_unresolved",
        ]
        note = (
            "Unavailable: the applicable jeepney schedule and geographic "
            "scope are not verified."
        )

    if ride.geometry_source == "gtfs_shape" and ride.geometry:
        if distance_source in (None, "unavailable"):
            distance_source = "historical_gtfs_shape"
        if distance_status in (None, "not_calculated"):
            distance_status = "available"
        note += (
            " Historical GTFS shape distance is available but does not verify "
            "current operated roads or service."
        )
    elif (
        quote is not None
        and distance_source is None
        and distance_status is None
    ):
        source = quote.get("distance_source")
        status = quote.get("distance_status")
        if isinstance(source, str):
            distance_source = source
        if isinstance(status, str):
            distance_status = status
    if distance_source is None:
        distance_source = "unavailable"
    if distance_status is None:
        distance_status = "not_calculated"
    if note_override is not None:
        note = note_override
    elif "fractional_kilometer_rule_unresolved" in availability_reasons:
        note += " Unresolved fractional-kilometre charging."
    if "distance_unavailable_or_invalid" in (extra_reasons or []):
        note += f" Distance is unavailable or invalid ({distance_status})."
    if extra_reasons:
        availability_reasons.extend(extra_reasons)

    return {
        "currency": "PHP",
        "minimum": None,
        "maximum": None,
        "status": "unavailable",
        "availability_reasons": availability_reasons,
        "fare_basis": fare_basis,
        "distance_source": distance_source,
        "distance_status": distance_status,
        "note": note,
    }


def _sum_fare_ranges(
    ranges: list[dict[str, object]],
) -> dict[str, object] | None:
    if not ranges or any(
        fare_range.get("status") not in ("available", "provisional")
        or isinstance(fare_range.get("minimum"), bool)
        or not isinstance(fare_range.get("minimum"), (int, float))
        or not math.isfinite(float(fare_range["minimum"]))
        or isinstance(fare_range.get("maximum"), bool)
        or not isinstance(fare_range.get("maximum"), (int, float))
        or not math.isfinite(float(fare_range["maximum"]))
        or float(fare_range["minimum"]) > float(fare_range["maximum"])
        for fare_range in ranges
    ):
        return None
    is_provisional = any(
        item.get("status") == "provisional" for item in ranges
    )
    return {
        "currency": "PHP",
        "minimum": sum(float(item["minimum"]) for item in ranges),
        "maximum": sum(float(item["maximum"]) for item in ranges),
        "status": "provisional" if is_provisional else "available",
        "fare_basis": {
            "passenger": "regular",
            "discounts_included": False,
            "legs": [item["fare_basis"] for item in ranges],
        },
        "distance_source": (
            ranges[0]["distance_source"]
            if all(
                item.get("distance_source") == ranges[0].get("distance_source")
                for item in ranges
            )
            else "multiple"
        ),
        "distance_status": "available",
        "note": (
            "Sum of complete per-leg regular-fare ranges; provisional "
            "estimates are not guaranteed to contain the actual fare."
            if is_provisional
            else "Sum of exact supported per-leg regular fares."
        ),
    }


def _rides_from_response(
    data: TransitData, itinerary: dict[str, object]
) -> list[Ride]:
    rides: list[Ride] = []
    for ride_data in itinerary["rides"]:  # type: ignore[union-attr]
        if not isinstance(ride_data, dict):
            continue
        boarding = data.stops[str(ride_data["boarding_stop"]["id"])]  # type: ignore[index]
        alighting = data.stops[str(ride_data["alighting_stop"]["id"])]  # type: ignore[index]
        route = data.routes[str(ride_data["route_id"])]
        pattern = data.rides_by_origin.get(boarding.id, [])
        ride = next(
            (
                candidate
                for candidate in pattern
                if candidate.route.id == route.id
                and candidate.stops[-1].id == alighting.id
            ),
            None,
        )
        if ride is not None:
            rides.append(ride)
    return rides


def _coordinate(payload: dict[str, object], field: str) -> tuple[float, float]:
    value = payload.get(field)
    if not isinstance(value, dict):
        raise ValueError(f"{field} must be an object with latitude and longitude.")
    latitude = value.get("latitude")
    longitude = value.get("longitude")
    if isinstance(latitude, bool) or not isinstance(latitude, (int, float)):
        raise ValueError(f"{field}.latitude must be a number.")
    if isinstance(longitude, bool) or not isinstance(longitude, (int, float)):
        raise ValueError(f"{field}.longitude must be a number.")
    latitude = float(latitude)
    longitude = float(longitude)
    if not math.isfinite(latitude) or not -90 <= latitude <= 90:
        raise ValueError(f"{field}.latitude is out of range.")
    if not math.isfinite(longitude) or not -180 <= longitude <= 180:
        raise ValueError(f"{field}.longitude is out of range.")
    return latitude, longitude


def _parse_departure_time(value: object) -> datetime:
    if value is None:
        return datetime.now(MANILA_TIMEZONE)
    if not isinstance(value, str) or not value or len(value) > 40:
        raise ValueError("departure_time must be an ISO-8601 timestamp.")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise ValueError("departure_time must be an ISO-8601 timestamp.") from error
    if parsed.tzinfo is None:
        return parsed.replace(tzinfo=MANILA_TIMEZONE)
    return parsed.astimezone(MANILA_TIMEZONE)


if __name__ == "__main__":
    server = create_server()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
