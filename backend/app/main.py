from __future__ import annotations

from collections.abc import AsyncIterator
import csv
import os
from collections import defaultdict
from contextlib import asynccontextmanager
from dataclasses import dataclass
from io import StringIO
from pathlib import Path
from typing import Annotated, Literal
from urllib.parse import urlsplit

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, ConfigDict, Field
from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from .database import Database
from .database_api import router as database_router

PROJECT_ROOT = Path(__file__).resolve().parents[2]
DATA_ROOT = PROJECT_ROOT / "docs" / "data"


TransitMode = Literal["lrt1", "lrt2", "bus", "jeepney"]
DEVELOPMENT_CORS_ORIGINS = (
    "http://localhost:7357",
    "http://127.0.0.1:7357",
    "http://localhost:55500",
    "http://127.0.0.1:55500",
)
MAX_REQUEST_BODY_BYTES = 16 * 1024


class RequestBodyLimitMiddleware:
    def __init__(self, app: ASGIApp, max_body_bytes: int) -> None:
        self.app = app
        self.max_body_bytes = max_body_bytes

    async def __call__(
        self, scope: Scope, receive: Receive, send: Send
    ) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        body = bytearray()
        more_body = True
        while more_body:
            message = await receive()
            if message["type"] == "http.disconnect":
                return
            chunk = message.get("body", b"")
            if len(body) + len(chunk) > self.max_body_bytes:
                response = JSONResponse(
                    status_code=413,
                    content={"detail": "Request body is too large."},
                )
                await response(scope, receive, send)
                return
            body.extend(chunk)
            more_body = message.get("more_body", False)

        body_sent = False

        async def receive_with_body() -> Message:
            nonlocal body_sent
            if not body_sent:
                body_sent = True
                return {
                    "type": "http.request",
                    "body": bytes(body),
                    "more_body": False,
                }
            return await receive()

        await self.app(scope, receive_with_body, send)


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


class StopResponse(BaseModel):
    id: str
    name: str
    latitude: float
    longitude: float


class RideResponse(BaseModel):
    route_id: str
    route_name: str
    route_long_name: str
    mode: TransitMode
    boarding_stop: StopResponse
    alighting_stop: StopResponse
    stop_count: int


class ItineraryResponse(BaseModel):
    transfers: int
    rides: list[RideResponse]


class RoutePlanRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    origin_stop_id: str = Field(min_length=1, max_length=100)
    destination_stop_id: str = Field(min_length=1, max_length=100)
    max_results: int = Field(default=5, ge=1, le=10)


class TransitData:
    def __init__(
        self,
        stops: dict[str, Stop],
        routes: dict[str, Route],
        rides_by_origin: dict[str, list[Ride]],
        route_patterns: dict[str, tuple[tuple[str, ...], ...]] | None = None,
    ) -> None:
        self.stops = stops
        self.routes = routes
        self.rides_by_origin = rides_by_origin
        self.route_patterns = route_patterns if route_patterns is not None else {}

    @classmethod
    def from_csv_strings(
        cls,
        *,
        stops_csv: str,
        routes_csv: str,
        trips_csv: str,
        stop_times_csv: str,
        route_modes_csv: str,
    ) -> TransitData:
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
            _build_route_patterns(trips, stop_times),
        )

    @classmethod
    def load(cls, data_root: Path = DATA_ROOT) -> TransitData:
        gtfs_root = data_root / "gtfs"
        stops = _load_stops(gtfs_root / "stops.txt")
        route_modes = _load_route_modes(data_root / "reference" / "route_modes.csv")
        routes = _load_routes(gtfs_root / "routes.txt", route_modes)
        trips = _load_trips(gtfs_root / "trips.txt", routes)
        stop_times = _load_stop_times(gtfs_root / "stop_times.txt", trips, stops)
        rides_by_origin = _build_rides(stops, routes, trips, stop_times)
        return cls(
            stops,
            routes,
            rides_by_origin,
            _build_route_patterns(trips, stop_times),
        )

    def search_stops(self, query: str, limit: int, offset: int) -> list[Stop]:
        normalized_query = query.strip().casefold()
        matches = (
            stop
            for stop in self.stops.values()
            if not normalized_query or normalized_query in stop.name.casefold()
        )
        ordered_matches = sorted(
            matches, key=lambda stop: (stop.name.casefold(), stop.id)
        )
        return ordered_matches[offset : offset + limit]

    def plan_route(
        self, origin_stop_id: str, destination_stop_id: str, max_results: int
    ) -> list[ItineraryResponse]:
        if origin_stop_id not in self.stops:
            raise HTTPException(status_code=404, detail="Origin stop was not found.")
        if destination_stop_id not in self.stops:
            raise HTTPException(
                status_code=404, detail="Destination stop was not found."
            )
        if origin_stop_id == destination_stop_id:
            return []

        candidates: list[tuple[Ride, ...]] = []
        seen: set[tuple[tuple[str, str, str], ...]] = set()

        def add_candidate(rides: tuple[Ride, ...]) -> None:
            key = tuple(
                (
                    ride.route.id,
                    ride.stops[0].id,
                    ride.stops[-1].id,
                )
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
            ItineraryResponse(
                transfers=len(itinerary) - 1,
                rides=[
                    RideResponse(
                        route_id=ride.route.id,
                        route_name=ride.route.short_name,
                        route_long_name=ride.route.long_name,
                        mode=ride.route.mode,
                        boarding_stop=_stop_response(ride.stops[0]),
                        alighting_stop=_stop_response(ride.stops[-1]),
                        stop_count=len(ride.stops) - 1,
                    )
                    for ride in itinerary
                ],
            )
            for itinerary in candidates[:max_results]
        ]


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
        result[stop_id] = Stop(
            id=stop_id,
            name=_required(row, "stop_name", filename),
            latitude=latitude,
            longitude=longitude,
        )
    return result


def _load_route_modes(path: Path) -> dict[str, TransitMode]:
    return _load_route_modes_from_rows(_read_csv(path), path.name)


def _load_route_modes_from_rows(
    rows: list[dict[str, str]], filename: str = "route_modes.csv"
) -> dict[str, TransitMode]:
    modes: dict[str, TransitMode] = {}
    mode_by_name: dict[str, TransitMode] = {
        "lrt1": "lrt1",
        "lrt2": "lrt2",
        "bus": "bus",
        "jeepney": "jeepney",
    }
    for row in rows:
        route_id = _required(row, "route_id", filename)
        mode_name = _required(row, "mode", filename)
        mode = mode_by_name.get(mode_name)
        if mode is None:
            raise ValueError(f"{filename} has unsupported mode {mode_name}.")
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
            id=route_id,
            short_name=_required(row, "route_short_name", filename),
            long_name=row.get("route_long_name", "").strip(),
            mode=mode,
        )
    return result


def _load_trips(path: Path, routes: dict[str, Route]) -> dict[str, str]:
    return _load_trips_from_rows(_read_csv(path), routes, path.name)


def _load_trips_from_rows(
    rows: list[dict[str, str]],
    routes: dict[str, Route],
    filename: str = "trips.txt",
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
    for (route_id, pattern) in patterns:
        route = routes[route_id]
        for start in range(len(pattern) - 1):
            for end in range(start + 1, len(pattern)):
                stop_ids = pattern[start : end + 1]
                segment_key = (route_id, stop_ids)
                if segment_key in seen_segments:
                    continue
                seen_segments.add(segment_key)
                rides_by_origin[stop_ids[0]].append(
                    Ride(route=route, stops=tuple(stops[stop_id] for stop_id in stop_ids))
                )
    return dict(rides_by_origin)


def _build_route_patterns(
    trips: dict[str, str],
    stop_times: dict[str, list[tuple[int, str]]],
) -> dict[str, tuple[tuple[str, ...], ...]]:
    patterns_by_route: dict[str, set[tuple[str, ...]]] = defaultdict(set)
    for trip_id, trip_stop_times in stop_times.items():
        pattern = tuple(stop_id for _, stop_id in sorted(trip_stop_times))
        if len(pattern) > 1:
            patterns_by_route[trips[trip_id]].add(pattern)
    return {
        route_id: tuple(sorted(patterns))
        for route_id, patterns in patterns_by_route.items()
    }


def _read_csv_text(contents: str, filename: str) -> list[dict[str, str]]:
    reader = csv.DictReader(StringIO(contents))
    if reader.fieldnames is None:
        raise ValueError(f"{filename} is empty.")
    if len(set(reader.fieldnames)) != len(reader.fieldnames):
        raise ValueError(f"{filename} contains duplicate column names.")
    return list(reader)


def _stop_response(stop: Stop) -> StopResponse:
    return StopResponse(
        id=stop.id,
        name=stop.name,
        latitude=stop.latitude,
        longitude=stop.longitude,
    )


def _cors_origins(environment: str) -> tuple[str, ...]:
    configured_origins = os.getenv("QUICKROUTE_CORS_ORIGINS")
    if configured_origins is None:
        origins = DEVELOPMENT_CORS_ORIGINS if environment == "development" else ()
    else:
        origins = tuple(
            origin.strip()
            for origin in configured_origins.split(",")
            if origin.strip()
        )

    normalized_origins: list[str] = []
    for origin in origins:
        if origin == "*":
            raise ValueError("Wildcard CORS origins are not allowed.")
        parsed = urlsplit(origin)
        try:
            has_valid_port = parsed.port is None or 1 <= parsed.port <= 65535
        except ValueError:
            has_valid_port = False
        if (
            parsed.scheme not in {"http", "https"}
            or parsed.hostname is None
            or parsed.username is not None
            or parsed.password is not None
            or parsed.path
            or parsed.query
            or parsed.fragment
            or not has_valid_port
            or origin != f"{parsed.scheme}://{parsed.netloc}"
        ):
            raise ValueError(f"Invalid CORS origin: {origin!r}.")
        if environment == "production" and parsed.scheme != "https":
            raise ValueError("Production CORS origins must use HTTPS.")
        if origin not in normalized_origins:
            normalized_origins.append(origin)
    return tuple(normalized_origins)


def create_app(
    data: TransitData | None = None,
    database_url: str | None = None,
) -> FastAPI:
    environment = os.getenv("QUICKROUTE_ENV", "development").strip().lower()
    if environment not in {"development", "production"}:
        raise ValueError("QUICKROUTE_ENV must be development or production.")
    cors_origins = _cors_origins(environment)
    transit_data = data if data is not None else TransitData.load()
    configured_database_url = (
        database_url
        if database_url is not None
        else os.getenv("DATABASE_URL", "").strip()
    )
    database = Database(configured_database_url) if configured_database_url else None
    is_production = environment == "production"

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        try:
            if database is not None:
                database.initialize(transit_data)
            yield
        finally:
            if database is not None:
                database.dispose()

    application = FastAPI(
        title="QuickRoute API",
        version="0.1.0",
        docs_url=None if is_production else "/docs",
        redoc_url=None,
        openapi_url=None if is_production else "/openapi.json",
        lifespan=lifespan,
    )
    application.state.transit_data = transit_data
    application.state.database = database
    application.include_router(database_router)
    application.add_middleware(
        RequestBodyLimitMiddleware,
        max_body_bytes=MAX_REQUEST_BODY_BYTES,
    )
    application.add_middleware(
        CORSMiddleware,
        allow_origins=list(cors_origins),
        allow_methods=["GET", "POST"],
        allow_headers=["content-type"],
        allow_credentials=False,
    )

    @application.get("/health")
    def health() -> dict[str, str]:
        return {"status": "ok"}

    @application.get("/api/v1/stops", response_model=list[StopResponse])
    def search_stops(
        q: Annotated[str, Query(max_length=100)] = "",
        limit: Annotated[int, Query(ge=1, le=50)] = 20,
        offset: Annotated[int, Query(ge=0, le=10_000)] = 0,
    ) -> list[StopResponse]:
        return [
            _stop_response(stop)
            for stop in transit_data.search_stops(
                query=q, limit=limit, offset=offset
            )
        ]

    @application.post(
        "/api/v1/routes/plan", response_model=list[ItineraryResponse]
    )
    def plan_route(request: RoutePlanRequest) -> list[ItineraryResponse]:
        return transit_data.plan_route(
            origin_stop_id=request.origin_stop_id,
            destination_stop_id=request.destination_stop_id,
            max_results=request.max_results,
        )

    return application


app = create_app()
