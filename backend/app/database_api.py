from __future__ import annotations

import logging
import math
from collections.abc import Iterator
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from .database import (
    Database,
    JeepneyRoute,
    Location,
    LrtLine,
    LrtStation,
)

logger = logging.getLogger(__name__)
router = APIRouter()


class LocationResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    name: str
    latitude: float
    longitude: float
    source: str
    data_vintage: str


class JeepneyRouteResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    short_name: str
    long_name: str
    mode_code: str
    source: str
    data_vintage: str


class LrtLineResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: str
    name: str
    mode_code: str
    source: str
    data_vintage: str


class NearbyStationResponse(BaseModel):
    id: str
    name: str
    line_id: str
    line_name: str
    latitude: float
    longitude: float
    distance_meters: int
    source: str
    data_vintage: str


def get_database_session(request: Request) -> Iterator[Session]:
    database: Database | None = request.app.state.database
    if database is None:
        raise HTTPException(status_code=503, detail="Database is not configured.")
    with database.session_factory() as session:
        yield session


@router.get("/api/health", response_model=None)
def database_health(request: Request) -> dict[str, str] | JSONResponse:
    database: Database | None = request.app.state.database
    if database is None:
        return JSONResponse(
            status_code=503,
            content={"status": "degraded", "database": "not_configured"},
        )
    try:
        database.check_connection()
    except SQLAlchemyError:
        logger.warning("QuickRoute database health check failed.")
        return JSONResponse(
            status_code=503,
            content={"status": "degraded", "database": "unavailable"},
        )
    return {"status": "ok", "database": "connected"}


@router.get("/api/locations", response_model=list[LocationResponse])
def list_locations(
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    offset: Annotated[int, Query(ge=0, le=10_000)] = 0,
    session: Session = Depends(get_database_session),
) -> list[Location]:
    statement = (
        select(Location)
        .order_by(Location.name, Location.id)
        .offset(offset)
        .limit(limit)
    )
    return list(session.scalars(statement))


@router.get("/api/locations/search", response_model=list[LocationResponse])
def search_locations(
    q: Annotated[str, Query(min_length=1, max_length=100)],
    limit: Annotated[int, Query(ge=1, le=100)] = 20,
    offset: Annotated[int, Query(ge=0, le=10_000)] = 0,
    session: Session = Depends(get_database_session),
) -> list[Location]:
    query = q.strip()
    if not query:
        raise HTTPException(status_code=422, detail="Search text cannot be empty.")
    escaped_query = query.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    statement = (
        select(Location)
        .where(Location.name.ilike(f"%{escaped_query}%", escape="\\"))
        .order_by(Location.name, Location.id)
        .offset(offset)
        .limit(limit)
    )
    return list(session.scalars(statement))


@router.get("/api/routes/jeepneys", response_model=list[JeepneyRouteResponse])
def list_jeepney_routes(
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    offset: Annotated[int, Query(ge=0, le=10_000)] = 0,
    session: Session = Depends(get_database_session),
) -> list[JeepneyRoute]:
    statement = (
        select(JeepneyRoute)
        .order_by(JeepneyRoute.short_name, JeepneyRoute.id)
        .offset(offset)
        .limit(limit)
    )
    return list(session.scalars(statement))


@router.get("/api/routes/lrt", response_model=list[LrtLineResponse])
def list_lrt_lines(
    session: Session = Depends(get_database_session),
) -> list[LrtLine]:
    return list(session.scalars(select(LrtLine).order_by(LrtLine.id)))


@router.get("/api/stations/nearby", response_model=list[NearbyStationResponse])
def nearby_stations(
    latitude: Annotated[
        float, Query(ge=-90, le=90, allow_inf_nan=False)
    ],
    longitude: Annotated[
        float, Query(ge=-180, le=180, allow_inf_nan=False)
    ],
    radius_meters: Annotated[int, Query(ge=1, le=50_000)] = 5_000,
    limit: Annotated[int, Query(ge=1, le=50)] = 10,
    session: Session = Depends(get_database_session),
) -> list[NearbyStationResponse]:
    statement = (
        select(LrtStation, LrtLine, Location)
        .join(LrtLine, LrtStation.line_id == LrtLine.id)
        .join(Location, LrtStation.location_id == Location.id)
    )
    nearby: list[NearbyStationResponse] = []
    for station, line, location in session.execute(statement):
        distance = _distance_meters(
            latitude,
            longitude,
            location.latitude,
            location.longitude,
        )
        if distance <= radius_meters:
            nearby.append(
                NearbyStationResponse(
                    id=location.id,
                    name=location.name,
                    line_id=line.id,
                    line_name=line.name,
                    latitude=location.latitude,
                    longitude=location.longitude,
                    distance_meters=round(distance),
                    source=location.source,
                    data_vintage=location.data_vintage,
                )
            )
    nearby.sort(key=lambda station: (station.distance_meters, station.id))
    return nearby[:limit]


def _distance_meters(
    latitude_a: float,
    longitude_a: float,
    latitude_b: float,
    longitude_b: float,
) -> float:
    lat_a = math.radians(latitude_a)
    lat_b = math.radians(latitude_b)
    lat_delta = lat_b - lat_a
    lon_delta = math.radians(longitude_b - longitude_a)
    haversine = (
        math.sin(lat_delta / 2) ** 2
        + math.cos(lat_a) * math.cos(lat_b) * math.sin(lon_delta / 2) ** 2
    )
    return 2 * 6_371_000 * math.asin(math.sqrt(min(1.0, haversine)))
