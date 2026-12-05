from __future__ import annotations

import csv
import json
import math
import os
from collections import defaultdict
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import StringIO
from pathlib import Path
from typing import Literal
from urllib.parse import urlsplit


PROJECT_ROOT = Path(__file__).resolve().parents[2]
DATA_ROOT = PROJECT_ROOT / "docs" / "data"
MAX_REQUEST_BODY_BYTES = 16 * 1024
DEFAULT_MAX_SNAP_DISTANCE_METERS = 1000
DATA_SOURCE = "Sakay.ph / DOTC GTFS"
DATA_VINTAGE = "2013-2015"

TransitMode = Literal["lrt1", "lrt2", "bus", "jeepney"]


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


@dataclass(frozen=True)
class Ride:
    route: Route
    stops: tuple[Stop, ...]


class TransitData:
    def __init__(
        self,
        stops: dict[str, Stop],
        routes: dict[str, Route],
        rides_by_origin: dict[str, list[Ride]],
    ) -> None:
        self.stops = stops
        self.routes = routes
        self.rides_by_origin = rides_by_origin

    @classmethod
    def from_csv_strings(
        cls,
        *,
        stops_csv: str,
        routes_csv: str,
        trips_csv: str,
        stop_times_csv: str,
        route_modes_csv: str,
    ) -> "TransitData":
        stops = _load_stops_from_rows(_read_csv_text(stops_csv, "stops.txt"))
        route_modes = _load_route_modes_from_rows(
            _read_csv_text(route_modes_csv, "route_modes.csv")
        )
        routes = _load_routes_from_rows(
            _read_csv_text(routes_csv, "routes.txt"), route_modes
        )
        trips = _load_trips_from_rows(_read_csv_text(trips_csv, "trips.txt"), routes)
        stop_times = _load_stop_times_from_rows(
            _read_csv_text(stop_times_csv, "stop_times.txt"), trips, stops
        )
        return cls(
            stops,
            routes,
            _build_rides(stops, routes, trips, stop_times),
        )

    @classmethod
    def load(cls, data_root: Path = DATA_ROOT) -> "TransitData":
        gtfs_root = data_root / "gtfs"
        stops = _load_stops(gtfs_root / "stops.txt")
        route_modes = _load_route_modes(data_root / "reference" / "route_modes.csv")
        routes = _load_routes(gtfs_root / "routes.txt", route_modes)
        trips = _load_trips(gtfs_root / "trips.txt", routes)
        stop_times = _load_stop_times(gtfs_root / "stop_times.txt", trips, stops)
        return cls(stops, routes, _build_rides(stops, routes, trips, stop_times))

    def nearest_stop(self, latitude: float, longitude: float) -> Stop:
        return min(
            self.stops.values(),
            key=lambda stop: haversine_meters(
                latitude, longitude, stop.latitude, stop.longitude
            ),
        )

    def plan_stop_ids(
        self, origin_stop_id: str, destination_stop_id: str, max_results: int
    ) -> list[dict[str, object]]:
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

        for first_ride in self.rides_by_origin.get(origin_stop_id, []):
            if first_ride.stops[-1].id == destination_stop_id:
                add_candidate((first_ride,))
                continue
            for next_ride in self.rides_by_origin.get(first_ride.stops[-1].id, []):
                if (
                    next_ride.stops[-1].id == destination_stop_id
                    and next_ride.route.id != first_ride.route.id
                ):
                    add_candidate((first_ride, next_ride))

        candidates.sort(
            key=lambda itinerary: (
                len(itinerary) - 1,
                sum(len(ride.stops) - 1 for ride in itinerary),
                tuple(ride.route.short_name for ride in itinerary),
            )
        )

        return [
            {
                "transfers": len(itinerary) - 1,
                "rides": [_ride_response(ride) for ride in itinerary],
            }
            for itinerary in candidates[:max_results]
        ]


class FareCalculator:
    def __init__(self, path: Path = DATA_ROOT / "reference" / "fare_config.json") -> None:
        with path.open(encoding="utf-8") as source:
            decoded = json.load(source)
        if not isinstance(decoded, dict) or not isinstance(decoded.get("modes"), dict):
            raise ValueError("Fare configuration has no modes object.")
        self._modes = decoded["modes"]

    def quote(self, ride: Ride) -> dict[str, object] | None:
        key = {"lrt1": "lrt1", "lrt2": "lrt2", "jeepney": "jeepney", "bus": "bus"}[
            ride.route.mode
        ]
        rule = self._modes.get(key)
        if not isinstance(rule, dict) or rule.get("verified") is not True:
            return None
        if rule.get("type") == "station_matrix":
            return self._station_quote(rule, ride)
        return self._distance_quote(rule, ride)

    def _distance_quote(
        self, rule: dict[str, object], ride: Ride
    ) -> dict[str, object] | None:
        try:
            base = float(rule["base_fare"])
            base_km = float(rule["base_km"])
            per_km = float(rule["per_km"])
            discounted_base = float(rule["discounted_base_fare"])
            discounted_per_km = float(rule["discounted_per_km"])
            round_to = float(rule["round_to"])
        except (KeyError, TypeError, ValueError):
            return None
        distance_km = sum(
            haversine_meters(
                a.latitude, a.longitude, b.latitude, b.longitude
            )
            for a, b in zip(ride.stops, ride.stops[1:])
        ) / 1000
        extra_km = max(0.0, distance_km - base_km)
        regular = _round_fare(base + extra_km * per_km, round_to)
        discounted = _round_fare(
            discounted_base + extra_km * discounted_per_km, round_to
        )
        return {
            "regular": regular,
            "student": discounted,
            "senior": discounted,
            "pwd": discounted,
            "source": rule.get("source", ""),
            "effective_date": rule.get("effective"),
            "note": rule.get("note"),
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
        return {
            "regular": regular_result,
            "student": eligible,
            "senior": eligible,
            "pwd": eligible,
            "source": source,
            "effective_date": effective,
            "note": rule.get("note"),
        }


def _ride_response(ride: Ride) -> dict[str, object]:
    return {
        "route_id": ride.route.id,
        "route_name": ride.route.short_name,
        "route_long_name": ride.route.long_name,
        "mode": ride.route.mode,
        "boarding_stop": _stop_response(ride.stops[0]),
        "alighting_stop": _stop_response(ride.stops[-1]),
        "stop_count": len(ride.stops) - 1,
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


def _round_fare(value: float, increment: float) -> float:
    return round(round(value / increment) * increment, 2)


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


def _load_route_modes(path: Path) -> dict[str, TransitMode]:
    return _load_route_modes_from_rows(_read_csv(path), path.name)


def _load_route_modes_from_rows(
    rows: list[dict[str, str]], filename: str = "route_modes.csv"
) -> dict[str, TransitMode]:
    modes: dict[str, TransitMode] = {}
    mode_by_name = {"lrt1": "lrt1", "lrt2": "lrt2", "bus": "bus", "jeepney": "jeepney"}
    for row in rows:
        route_id = _required(row, "route_id", filename)
        mode = mode_by_name.get(_required(row, "mode", filename))
        if mode is None:
            raise ValueError(f"{filename} has unsupported mode.")
        if route_id in modes:
            raise ValueError(f"{filename} has duplicate route_id {route_id}.")
        modes[route_id] = mode
    return modes


def _load_routes(path: Path, route_modes: dict[str, TransitMode]) -> dict[str, Route]:
    return _load_routes_from_rows(_read_csv(path), route_modes, path.name)


def _load_routes_from_rows(
    rows: list[dict[str, str]],
    route_modes: dict[str, TransitMode],
    filename: str = "routes.txt",
) -> dict[str, Route]:
    result: dict[str, Route] = {}
    for row in rows:
        route_id = _required(row, "route_id", filename)
        mode = route_modes.get(route_id)
        if mode is None:
            raise ValueError(f"No route mode is defined for {route_id}.")
        if route_id in result:
            raise ValueError(f"{filename} has duplicate route_id {route_id}.")
        result[route_id] = Route(
            route_id,
            _required(row, "route_short_name", filename),
            row.get("route_long_name", "").strip(),
            mode,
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


def _load_stop_times(
    path: Path, trips: dict[str, str], stops: dict[str, Stop]
) -> dict[str, list[tuple[int, str]]]:
    return _load_stop_times_from_rows(_read_csv(path), trips, stops, path.name)


def _load_stop_times_from_rows(
    rows: list[dict[str, str]],
    trips: dict[str, str],
    stops: dict[str, Stop],
    filename: str = "stop_times.txt",
) -> dict[str, list[tuple[int, str]]]:
    result: dict[str, list[tuple[int, str]]] = defaultdict(list)
    for row in rows:
        trip_id = _required(row, "trip_id", filename)
        stop_id = _required(row, "stop_id", filename)
        if trip_id not in trips:
            raise ValueError(f"Stop time references unknown trip {trip_id}.")
        if stop_id not in stops:
            raise ValueError(f"Trip {trip_id} references unknown stop {stop_id}.")
        try:
            sequence = int(_required(row, "stop_sequence", filename))
        except ValueError as error:
            raise ValueError(f"{filename} has an invalid stop_sequence.") from error
        result[trip_id].append((sequence, stop_id))
    return result


def _build_rides(
    stops: dict[str, Stop],
    routes: dict[str, Route],
    trips: dict[str, str],
    stop_times: dict[str, list[tuple[int, str]]],
) -> dict[str, list[Ride]]:
    patterns: dict[tuple[str, tuple[str, ...]], None] = {}
    for trip_id, trip_stop_times in stop_times.items():
        ordered_ids = tuple(stop_id for _, stop_id in sorted(trip_stop_times))
        if len(ordered_ids) > 1:
            patterns[(trips[trip_id], ordered_ids)] = None

    rides_by_origin: dict[str, list[Ride]] = defaultdict(list)
    seen_segments: set[tuple[str, tuple[str, ...]]] = set()
    for route_id, pattern in patterns:
        route = routes[route_id]
        for start in range(len(pattern) - 1):
            for end in range(start + 1, len(pattern)):
                stop_ids = pattern[start : end + 1]
                segment_key = (route_id, stop_ids)
                if segment_key in seen_segments:
                    continue
                seen_segments.add(segment_key)
                rides_by_origin[stop_ids[0]].append(
                    Ride(route, tuple(stops[stop_id] for stop_id in stop_ids))
                )
    return dict(rides_by_origin)


def _cors_origins(environment: str) -> tuple[str, ...]:
    configured = os.getenv("QUICKROUTE_CORS_ORIGINS")
    if configured is None:
        if environment == "development":
            origins = (
                "http://localhost:7357",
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
            or (environment == "production" and parsed.scheme != "https")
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
                max_results = payload.get("max_results", 5)
                if isinstance(max_results, bool) or not isinstance(max_results, int):
                    raise ValueError("max_results must be an integer.")
                if not 1 <= max_results <= 10:
                    raise ValueError("max_results must be between 1 and 10.")
            except ValueError as error:
                self._send_json(422, {"error": {"code": "invalid_request", "message": str(error)}})
                return

            origin_stop = transit_data.nearest_stop(origin[0], origin[1])
            destination_stop = transit_data.nearest_stop(destination[0], destination[1])
            origin_distance = haversine_meters(
                origin[0], origin[1], origin_stop.latitude, origin_stop.longitude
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
            destination_distance = haversine_meters(
                destination[0],
                destination[1],
                destination_stop.latitude,
                destination_stop.longitude,
            )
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
            if origin_stop.id == destination_stop.id:
                itineraries: list[dict[str, object]] = []
            else:
                itineraries = transit_data.plan_stop_ids(
                    origin_stop.id, destination_stop.id, max_results
                )

            walking_distance_meters = round(origin_distance + destination_distance)
            routes: list[dict[str, object]] = []
            for index, itinerary in enumerate(itineraries, start=1):
                itinerary_legs = itinerary["rides"]
                rides = _rides_from_response(transit_data, itinerary)
                fare_quotes = [fare_calculator.quote(ride) for ride in rides]
                fares_by_passenger = {
                    passenger: _sum_known_fares(fare_quotes, passenger)
                    for passenger in ("regular", "student", "senior", "pwd")
                }
                legs = []
                for leg, quote in zip(itinerary_legs, fare_quotes):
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
                            },
                        }
                    )
                routes.append({
                    "id": f"gtfs-{index}",
                    "title": " + ".join(
                        f"{ride.route.mode} {ride.route.short_name}".strip()
                        for ride in rides
                    ),
                    "transfers": itinerary["transfers"],
                    "estimated_minutes": None,
                    "walking_distance_meters": walking_distance_meters,
                    "total_fare": fares_by_passenger["regular"],
                    "fares_by_passenger": fares_by_passenger,
                    "legs": legs,
                    "data_source": DATA_SOURCE,
                    "feed_vintage": DATA_VINTAGE,
                    "estimate_disclaimer": (
                        "Transit schedules and fares are estimates from a "
                        "2013–2015 GTFS feed. Access and egress distances are "
                        "straight-line estimates."
                    ),
                })

            self._send_json(200, {
                "routes": routes,
                "origin_stop": _stop_response(origin_stop),
                "destination_stop": _stop_response(destination_stop),
                "data_source": DATA_SOURCE,
                "feed_vintage": DATA_VINTAGE,
                "estimate_disclaimer": (
                    "Transit schedules and fares are estimates from a "
                    "2013–2015 GTFS feed. Access and egress distances are "
                    "straight-line estimates."
                ),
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


if __name__ == "__main__":
    server = create_server()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
