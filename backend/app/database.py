from __future__ import annotations

import hashlib
from typing import TYPE_CHECKING

from sqlalchemy import (
    Float,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    create_engine,
    select,
    text,
)
from sqlalchemy.engine import URL, make_url
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column, sessionmaker
from sqlalchemy.pool import StaticPool

if TYPE_CHECKING:
    from .main import TransitData

DATA_SOURCE = "Sakay.ph / DOTC GTFS"
DATA_VINTAGE = "2013-2015"


class Base(DeclarativeBase):
    pass


class TransportMode(Base):
    __tablename__ = "transport_modes"

    code: Mapped[str] = mapped_column(String(20), primary_key=True)
    label: Mapped[str] = mapped_column(String(40), nullable=False)


class Location(Base):
    __tablename__ = "locations"
    __table_args__ = (Index("ix_locations_name", "name"),)

    id: Mapped[str] = mapped_column(String(100), primary_key=True)
    name: Mapped[str] = mapped_column(String(255), nullable=False)
    latitude: Mapped[float] = mapped_column(Float, nullable=False)
    longitude: Mapped[float] = mapped_column(Float, nullable=False)
    source: Mapped[str] = mapped_column(String(100), nullable=False)
    data_vintage: Mapped[str] = mapped_column(String(20), nullable=False)


class JeepneyRoute(Base):
    __tablename__ = "jeepney_routes"

    id: Mapped[str] = mapped_column(String(100), primary_key=True)
    short_name: Mapped[str] = mapped_column(String(100), nullable=False)
    long_name: Mapped[str] = mapped_column(String(255), nullable=False)
    mode_code: Mapped[str] = mapped_column(
        ForeignKey("transport_modes.code"), nullable=False
    )
    source: Mapped[str] = mapped_column(String(100), nullable=False)
    data_vintage: Mapped[str] = mapped_column(String(20), nullable=False)


class JeepneyStop(Base):
    __tablename__ = "jeepney_stops"

    route_id: Mapped[str] = mapped_column(
        ForeignKey("jeepney_routes.id"), primary_key=True
    )
    pattern_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    sequence: Mapped[int] = mapped_column(Integer, primary_key=True)
    location_id: Mapped[str] = mapped_column(
        ForeignKey("locations.id"), nullable=False
    )


class JeepneyRouteSegment(Base):
    __tablename__ = "jeepney_route_segments"

    route_id: Mapped[str] = mapped_column(
        ForeignKey("jeepney_routes.id"), primary_key=True
    )
    pattern_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    sequence: Mapped[int] = mapped_column(Integer, primary_key=True)
    from_location_id: Mapped[str] = mapped_column(
        ForeignKey("locations.id"), nullable=False
    )
    to_location_id: Mapped[str] = mapped_column(
        ForeignKey("locations.id"), nullable=False
    )


class LrtLine(Base):
    __tablename__ = "lrt_lines"

    id: Mapped[str] = mapped_column(String(20), primary_key=True)
    name: Mapped[str] = mapped_column(String(40), nullable=False)
    mode_code: Mapped[str] = mapped_column(
        ForeignKey("transport_modes.code"), nullable=False
    )
    source: Mapped[str] = mapped_column(String(100), nullable=False)
    data_vintage: Mapped[str] = mapped_column(String(20), nullable=False)


class LrtStation(Base):
    __tablename__ = "lrt_stations"

    line_id: Mapped[str] = mapped_column(
        ForeignKey("lrt_lines.id"), primary_key=True
    )
    location_id: Mapped[str] = mapped_column(
        ForeignKey("locations.id"), primary_key=True
    )


class LrtStationConnection(Base):
    __tablename__ = "lrt_station_connections"
    __table_args__ = (
        ForeignKeyConstraint(
            ["from_line_id", "from_location_id"],
            ["lrt_stations.line_id", "lrt_stations.location_id"],
        ),
        ForeignKeyConstraint(
            ["to_line_id", "to_location_id"],
            ["lrt_stations.line_id", "lrt_stations.location_id"],
        ),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    from_line_id: Mapped[str] = mapped_column(String(20), nullable=False)
    from_location_id: Mapped[str] = mapped_column(String(100), nullable=False)
    to_line_id: Mapped[str] = mapped_column(String(20), nullable=False)
    to_location_id: Mapped[str] = mapped_column(String(100), nullable=False)
    connection_type: Mapped[str] = mapped_column(String(40), nullable=False)


def normalize_database_url(database_url: str) -> URL:
    url = make_url(database_url)
    if url.drivername in {"postgres", "postgresql"}:
        url = url.set(drivername="postgresql+psycopg")

    if url.get_backend_name() == "postgresql":
        if url.drivername != "postgresql+psycopg":
            raise ValueError("Use the supported PostgreSQL psycopg driver.")
        if url.host and url.host.casefold() not in {
            "localhost",
            "127.0.0.1",
            "::1",
        }:
            sslmode = url.query.get("sslmode")
            if sslmode == "disable":
                raise ValueError("Remote PostgreSQL connections must use TLS.")
            if sslmode is None:
                url = url.update_query_dict({"sslmode": "require"})
    elif url.get_backend_name() != "sqlite":
        raise ValueError("DATABASE_URL must use PostgreSQL or SQLite.")

    return url


class Database:
    def __init__(self, database_url: str) -> None:
        url = normalize_database_url(database_url)
        engine_options: dict[str, object] = {"pool_pre_ping": True}
        if url.get_backend_name() == "sqlite":
            engine_options["connect_args"] = {"check_same_thread": False}
            if url.database in {None, "", ":memory:"}:
                engine_options["poolclass"] = StaticPool
        else:
            engine_options["connect_args"] = {
                "connect_timeout": 5,
                "prepare_threshold": None,
            }

        self.engine = create_engine(url, **engine_options)
        self.session_factory = sessionmaker(
            bind=self.engine,
            autoflush=False,
            expire_on_commit=False,
        )

    def initialize(self, transit_data: TransitData) -> None:
        Base.metadata.create_all(self.engine)
        with self.session_factory.begin() as session:
            if session.scalar(select(Location.id).limit(1)) is not None:
                return
            self._seed(session, transit_data)

    def check_connection(self) -> None:
        with self.engine.connect() as connection:
            connection.execute(text("SELECT 1"))

    def dispose(self) -> None:
        self.engine.dispose()

    @staticmethod
    def _seed(session: Session, transit_data: TransitData) -> None:
        labels = {
            "lrt1": "LRT-1",
            "lrt2": "LRT-2",
            "bus": "Bus",
            "jeepney": "Jeepney",
        }
        session.add_all(
            TransportMode(code=code, label=label) for code, label in labels.items()
        )
        session.flush()

        session.add_all(
            Location(
                id=stop.id,
                name=stop.name,
                latitude=stop.latitude,
                longitude=stop.longitude,
                source=DATA_SOURCE,
                data_vintage=DATA_VINTAGE,
            )
            for stop in transit_data.stops.values()
        )
        session.flush()

        jeepney_routes: set[str] = set()
        lrt_modes: set[str] = set()
        for route in transit_data.routes.values():
            if route.mode == "jeepney":
                jeepney_routes.add(route.id)
                session.add(
                    JeepneyRoute(
                        id=route.id,
                        short_name=route.short_name,
                        long_name=route.long_name,
                        mode_code=route.mode,
                        source=DATA_SOURCE,
                        data_vintage=DATA_VINTAGE,
                    )
                )
            elif route.mode in {"lrt1", "lrt2"}:
                lrt_modes.add(route.mode)

        session.add_all(
            LrtLine(
                id=mode,
                name=labels[mode],
                mode_code=mode,
                source=DATA_SOURCE,
                data_vintage=DATA_VINTAGE,
            )
            for mode in sorted(lrt_modes)
        )
        session.flush()

        jeepney_stops: list[JeepneyStop] = []
        route_segments: list[JeepneyRouteSegment] = []
        lrt_stations: set[tuple[str, str]] = set()
        for route_id, patterns in transit_data.route_patterns.items():
            route = transit_data.routes[route_id]
            for pattern in patterns:
                if route_id in jeepney_routes:
                    pattern_id = hashlib.sha256(
                        "\0".join(pattern).encode("utf-8")
                    ).hexdigest()
                    jeepney_stops.extend(
                        JeepneyStop(
                            route_id=route_id,
                            pattern_id=pattern_id,
                            sequence=sequence,
                            location_id=location_id,
                        )
                        for sequence, location_id in enumerate(pattern)
                    )
                    route_segments.extend(
                        JeepneyRouteSegment(
                            route_id=route_id,
                            pattern_id=pattern_id,
                            sequence=sequence,
                            from_location_id=from_location_id,
                            to_location_id=to_location_id,
                        )
                        for sequence, (from_location_id, to_location_id) in enumerate(
                            zip(pattern, pattern[1:])
                        )
                    )
                elif route.mode in {"lrt1", "lrt2"}:
                    lrt_stations.update((route.mode, location_id) for location_id in pattern)

        session.add_all(jeepney_stops)
        session.add_all(route_segments)
        session.add_all(
            LrtStation(line_id=line_id, location_id=location_id)
            for line_id, location_id in sorted(lrt_stations)
        )
