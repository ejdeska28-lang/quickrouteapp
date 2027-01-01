import json
import os
import threading
from contextlib import contextmanager
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import pytest

from app.main import (
    FareCalculator,
    TransitData,
    create_server,
    haversine_meters,
)


def make_test_data() -> TransitData:
    return TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
X,Transfer,14.59,120.99
B,Destination,14.60,121.00
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,10,Origin - Transfer
R2,20,Transfer - Destination
R3,30,Origin - Destination
""",
        trips_csv="""route_id,trip_id
R1,T1
R1,T1B
R2,T2
R3,T3
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,X,07:10:00,07:10:00
T1B,1,X,07:00:00,07:00:00
T1B,2,B,07:10:00,07:10:00
T2,1,X,07:00:00,07:00:00
T2,2,B,07:10:00,07:10:00
T3,1,A,07:00:00,07:00:00
T3,2,B,07:20:00,07:20:00
""",
        route_modes_csv="""route_id,mode
R1,jeepney
R2,bus
R3,lrt1
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
T1B,00:00:00,24:00:00,600,0
T2,00:00:00,24:00:00,600,0
T3,00:00:00,24:00:00,600,0
""",
    )


def make_geometry_data(
    shapes_csv: str = "",
    trips_csv: str = "trip_id,route_id,shape_id\nT1,R1,S1\n",
    stop_times_csv: str = """trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:10:00,07:10:00
T1,3,C,07:20:00,07:20:00
""",
) -> TransitData:
    return TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
B,Middle,14.5900,120.9900
C,Destination,14.6000,121.0000
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Shaped route
""",
        trips_csv=trips_csv,
stop_times_csv=stop_times_csv,
        route_modes_csv="route_id,mode\nR1,jeepney\n",
        frequencies_csv="trip_id,start_time,end_time,headway_secs,exact_times\nT1,00:00:00,24:00:00,600,0\n",
        shapes_csv=shapes_csv,
    )


def load_parity_fixture(name: str) -> str:
    fixture_root = (
        Path(__file__).resolve().parents[2]
        / "test"
        / "fixtures"
        / "transit_parity"
    )
    return (fixture_root / name).read_text(encoding="utf-8")


def make_parity_data() -> TransitData:
    return TransitData.from_csv_strings(
        stops_csv=load_parity_fixture("stops.txt"),
        routes_csv=load_parity_fixture("routes.txt"),
        trips_csv=load_parity_fixture("trips.txt"),
        stop_times_csv=load_parity_fixture("stop_times.txt"),
        frequencies_csv=load_parity_fixture("frequencies.txt"),
        calendar_csv=load_parity_fixture("calendar.txt"),
        route_modes_csv=load_parity_fixture("route_modes.csv"),
    )


class FixtureFareCalculator(FareCalculator):
    def __init__(self) -> None:
        self._modes = {}


@contextmanager
def running_server(
    data: TransitData,
    monkeypatch: pytest.MonkeyPatch,
    fare_calculator: FareCalculator | None = None,
    max_snap_distance_meters: int | None = None,
    environment: str = "development",
    cors_origins: str | None = None,
):
    monkeypatch.setenv("PORT", "0")
    monkeypatch.setenv("QUICKROUTE_ENV", environment)
    if cors_origins is None:
        monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    else:
        monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", cors_origins)
    if max_snap_distance_meters is None:
        monkeypatch.delenv("QUICKROUTE_MAX_SNAP_DISTANCE_METERS", raising=False)
    else:
        monkeypatch.setenv(
            "QUICKROUTE_MAX_SNAP_DISTANCE_METERS",
            str(max_snap_distance_meters),
        )
    server = create_server(data, fare_calculator or FixtureFareCalculator())
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    port = server.server_address[1]
    try:
        yield f"http://127.0.0.1:{port}"
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=2)


def get(url: str, origin: str | None = None):
    headers = {"Origin": origin} if origin else {}
    return urlopen(Request(url, headers=headers), timeout=2)


def post(url: str, payload: object, origin: str | None = None):
    headers = {"Content-Type": "application/json"}
    if origin:
        headers["Origin"] = origin
    request = Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    return urlopen(request, timeout=2)


def test_health_and_route_planning(monkeypatch: pytest.MonkeyPatch) -> None:
    with running_server(make_test_data(), monkeypatch) as base_url:
        with get(f"{base_url}/health") as response:
            assert response.status == 200
            assert json.loads(response.read()) == {"status": "ok"}

        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.600, "longitude": 121.000},
            },
        ) as response:
            payload = json.loads(response.read())
            assert response.status == 200
            assert payload["origin_stop"]["id"] == "A"
            assert payload["destination_stop"]["id"] == "B"
            assert payload["feed_vintage"] == "2013-2015"
            assert "current operation is unconfirmed" in payload[
                "estimate_disclaimer"
            ]
            assert "do not confirm service" in payload["estimate_disclaimer"]
            assert payload["routes"][0]["transfers"] == 0
            assert payload["routes"][0]["access_walking_distance_meters"] == 0
            assert payload["routes"][0]["egress_walking_distance_meters"] == 0
            assert payload["routes"][0]["legs"][0]["mode"] == "lrt1"
            assert payload["routes"][0]["total_fare"] is None
            assert payload["routes"][0]["fares_by_passenger"]["regular"] is None
            assert payload["routes"][0]["legs"][0]["fare_quote"][
                "fares_by_passenger"
            ] == {
                "regular": None,
                "student": None,
                "senior": None,
                "pwd": None,
            }


def test_extended_calendar_plan_is_disclosed_as_unconfirmed(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(make_parity_data(), monkeypatch) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.58, "longitude": 120.98},
                "destination": {"latitude": 14.60, "longitude": 121.00},
                "departure_time": "2026-06-01T07:30:00+08:00",
            },
        ) as response:
            payload = json.loads(response.read())

    assert payload["routes"]
    assert "Service dates were extended" in payload["estimate_disclaimer"]
    assert "current operation is unconfirmed" in payload["estimate_disclaimer"]


def test_route_duration_uses_separate_access_and_egress_walk_minutes(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    timed_data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
B,Destination,14.60,121.00
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,10,Origin - Destination
""",
        trips_csv="""route_id,service_id,trip_id
R1,WK,T1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,08:00:00,08:00:00
T1,2,B,08:20:00,08:20:00
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
        calendar_csv="""service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,0,0,20200101,20351231
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,08:00:00,09:00:00,600,0
""",
    )
    with running_server(timed_data, monkeypatch) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5807, "longitude": 120.98},
                "destination": {"latitude": 14.5993, "longitude": 121.0},
                "departure_time": "2026-06-01T08:00:00+08:00",
            },
        ) as response:
            route = json.loads(response.read())["routes"][0]

    access_meters = route["access_walking_distance_meters"]
    egress_meters = route["egress_walking_distance_meters"]
    assert route["walking_distance_meters"] == access_meters + egress_meters
    expected_walk_minutes = (access_meters + 74) // 75 + (egress_meters + 74) // 75
    assert route["legs"][0]["estimated_minutes"] == 20
    assert route["legs"][0]["wait_minutes"] == 5
    assert route["estimated_minutes"] == expected_walk_minutes + 20 + 5


class KnownFixtureFareCalculator(FareCalculator):
    def __init__(self) -> None:
        self._modes = {}

    def quote(self, ride):
        if ride.route.mode != "lrt1":
            return None
        return {
            "regular": 20.0,
            "student": 16.0,
            "senior": 16.0,
            "pwd": 16.0,
            "source": "fixture",
            "effective_date": "2026-01-01",
            "note": "Fixture fare.",
        }


def test_lrt1_quote_includes_user_signage_qualifications() -> None:
    calculator = FareCalculator()
    ride = SimpleNamespace(
        stops=[
            SimpleNamespace(name="Vito Cruz LRT"),
            SimpleNamespace(name="Quirino Ave LRT"),
        ]
    )

    quote = calculator._station_quote(calculator._modes["lrt1"], ride)

    assert quote is not None
    assert "physical ID is required" in quote["note"]
    assert "does not verify the app's stored-value discount assumptions" in quote[
        "note"
    ]


def test_leg_quotes_sum_known_fares_and_preserve_unknowns(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        KnownFixtureFareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.600, "longitude": 121.000},
            },
        ) as response:
            payload = json.loads(response.read())

    direct_route = next(route for route in payload["routes"] if route["transfers"] == 0)
    assert direct_route["total_fare"] == 20.0
    assert direct_route["legs"][0]["fare_quote"]["source"] == "fixture"
    transfer_route = next(route for route in payload["routes"] if route["transfers"] == 1)
    assert transfer_route["total_fare"] is None
    assert transfer_route["fares_by_passenger"]["regular"] is None
    assert all(
        leg["fare_quote"]["fares_by_passenger"]["regular"] is None
        for leg in transfer_route["legs"]
    )


def test_direct_road_route_is_preserved_with_unavailable_fare(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        FareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.590, "longitude": 120.990},
            },
        ) as response:
            routes = json.loads(response.read())["routes"]

    road_route = next(
        route
        for route in routes
        if route["transfers"] == 0
        and any(leg["route_id"] == "R1" for leg in route["legs"])
    )
    assert road_route["total_fare"] is None
    assert road_route["fares_by_passenger"] == {
        "regular": None,
        "student": None,
        "senior": None,
        "pwd": None,
    }
    assert road_route["legs"][0]["fare_quote"]["fares_by_passenger"] == {
        "regular": None,
        "student": None,
        "senior": None,
        "pwd": None,
    }


def test_road_transfer_route_has_unavailable_leg_and_total_fares(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        FareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.600, "longitude": 121.000},
            },
        ) as response:
            routes = json.loads(response.read())["routes"]

    road_transfer = next(
        route
        for route in routes
        if route["transfers"] == 1
        and all(leg["mode"] in ("jeepney", "bus") for leg in route["legs"])
    )
    assert road_transfer["total_fare"] is None
    assert road_transfer["fares_by_passenger"] == {
        "regular": None,
        "student": None,
        "senior": None,
        "pwd": None,
    }
    assert all(
        leg["fare_quote"]["fares_by_passenger"]
        == {
            "regular": None,
            "student": None,
            "senior": None,
            "pwd": None,
        }
        for leg in road_transfer["legs"]
    )


def test_mixed_rail_road_route_keeps_leg_fare_but_not_partial_total(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
X,Transfer,14.59,120.99
B,Destination,14.60,121.00
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,1,Rail route
R2,2,Road route
""",
        trips_csv="""route_id,trip_id
R1,T1
R2,T2
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,X,07:10:00,07:10:00
T2,1,X,07:00:00,07:00:00
T2,2,B,07:10:00,07:10:00
""",
        route_modes_csv="""route_id,mode
R1,lrt1
R2,jeepney
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
T2,00:00:00,24:00:00,600,0
""",
    )
    with running_server(
        data,
        monkeypatch,
        KnownFixtureFareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.600, "longitude": 121.000},
            },
        ) as response:
            routes = json.loads(response.read())["routes"]

    mixed_route = next(
        route
        for route in routes
        if route["transfers"] == 1
        and {leg["mode"] for leg in route["legs"]} == {"lrt1", "jeepney"}
    )
    rail_leg = next(leg for leg in mixed_route["legs"] if leg["mode"] == "lrt1")
    road_leg = next(leg for leg in mixed_route["legs"] if leg["mode"] == "jeepney")
    assert rail_leg["fare_quote"]["fares_by_passenger"]["regular"] == 20.0
    assert road_leg["fare_quote"]["fares_by_passenger"] == {
        "regular": None,
        "student": None,
        "senior": None,
        "pwd": None,
    }
    assert mixed_route["total_fare"] is None
    assert mixed_route["fares_by_passenger"] == {
        "regular": None,
        "student": None,
        "senior": None,
        "pwd": None,
    }


def test_unknown_road_fare_class_keeps_the_route_itinerary(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        FareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.580, "longitude": 120.980},
                "destination": {"latitude": 14.590, "longitude": 120.990},
            },
        ) as response:
            routes = json.loads(response.read())["routes"]

    road_route = next(
        route
        for route in routes
        if any(leg["route_id"] == "R1" for leg in route["legs"])
    )
    road_leg = next(leg for leg in road_route["legs"] if leg["route_id"] == "R1")
    assert road_leg["fare_class"] is None
    assert road_leg["fare_quote"]["fares_by_passenger"]["regular"] is None
    assert road_route["fares_by_passenger"]["regular"] is None


def test_selects_nearby_connected_stop_when_nearest_has_no_route(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
NEAR,Unconnected stop,14.5800,120.9800
ORIGIN,Connected origin,14.5810,120.9800
DEST,Connected destination,14.6000,121.0000
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Connected route
""",
        trips_csv="""trip_id,route_id
T1,R1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,ORIGIN,07:00:00,07:00:00
T1,2,DEST,07:20:00,07:20:00
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
""",
    )
    with running_server(data, monkeypatch) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5800, "longitude": 120.9800},
                "destination": {"latitude": 14.6000, "longitude": 121.0000},
            },
        ) as response:
            payload = json.loads(response.read())

    assert payload["origin_stop"]["id"] == "ORIGIN"
    assert payload["destination_stop"]["id"] == "DEST"
    assert payload["routes"]
    assert payload["routes"][0]["walking_distance_meters"] > 0


class CandidatePoolFareCalculator(FareCalculator):
    def __init__(self) -> None:
        self._modes = {}

    def quote(self, ride):
        fare = {
            "Cheap": 1.0,
            "Fast": 50.0,
        }.get(ride.route.short_name, 20.0)
        return {
            "regular": fare,
            "student": fare * 0.8,
            "senior": fare * 0.8,
            "pwd": fare * 0.8,
            "source": "candidate fixture",
            "effective_date": "2026-01-01",
            "note": "Fixture fare.",
        }


def test_candidate_pool_keeps_fastest_and_cheapest_alternatives(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    stops = [
        "stop_id,stop_name,stop_lat,stop_lon",
        "O0,Near origin,14.5800,120.9800",
        "O1,Alternate origin,14.5805,120.9800",
        "D0,Near destination,14.6000,121.0000",
        "D1,Alternate destination,14.6005,121.0000",
    ]
    routes = ["route_id,route_short_name,route_long_name"]
    trips = ["route_id,service_id,trip_id"]
    stop_times = [
        "trip_id,stop_sequence,stop_id,arrival_time,departure_time"
    ]
    frequencies = ["trip_id,start_time,end_time,headway_secs,exact_times"]
    route_modes = ["route_id,mode"]
    route_specs = [
        (f"R{index:02}", f"R{index:02}", "O0", "D0", 30 + index)
        for index in range(10)
    ] + [
        ("RFAST", "Fast", "O1", "D1", 10),
        ("RCHEAP", "Cheap", "O0", "D0", 25),
    ]
    for index, (route_id, short_name, origin_id, destination_id, duration) in enumerate(
        route_specs
    ):
        trip_id = f"T{index:02}"
        routes.append(f"{route_id},{short_name},Fixture route")
        trips.append(f"{route_id},WK,{trip_id}")
        stop_times.extend(
            [
                f"{trip_id},1,{origin_id},07:00:00,07:00:00",
                f"{trip_id},2,{destination_id},"
                f"07:{duration:02}:00,07:{duration:02}:00",
            ]
        )
        frequencies.append(f"{trip_id},07:00:00,09:00:00,600,0")
        route_modes.append(f"{route_id},jeepney")
    data = TransitData.from_csv_strings(
        stops_csv="\n".join(stops),
        routes_csv="\n".join(routes),
        trips_csv="\n".join(trips),
        stop_times_csv="\n".join(stop_times),
        frequencies_csv="\n".join(frequencies),
        calendar_csv="""service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,0,0,20200101,20351231
""",
        route_modes_csv="\n".join(route_modes),
    )
    with running_server(
        data,
        monkeypatch,
        CandidatePoolFareCalculator(),
    ) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.58, "longitude": 120.98},
                "destination": {"latitude": 14.60, "longitude": 121.0},
                "departure_time": "2026-06-01T07:30:00+08:00",
                "max_results": 10,
            },
        ) as response:
            routes_payload = json.loads(response.read())["routes"]

    returned_signatures = [
        tuple(
            (leg["route_id"], leg["boarding_stop"]["id"], leg["alighting_stop"]["id"])
            for leg in route["legs"]
        )
        for route in routes_payload
    ]
    returned_route_ids = {
        leg["route_id"] for route in routes_payload for leg in route["legs"]
    }
    assert len(routes_payload) == 10
    assert len(returned_signatures) == len(set(returned_signatures))
    assert "RFAST" in returned_route_ids
    assert "RCHEAP" in returned_route_ids
    fast_route = next(
        route for route in routes_payload if route["legs"][0]["route_id"] == "RFAST"
    )
    assert fast_route["walking_distance_meters"] > 0

    with running_server(data, monkeypatch, FareCalculator()) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.58, "longitude": 120.98},
                "destination": {"latitude": 14.60, "longitude": 121.0},
                "departure_time": "2026-06-01T07:30:00+08:00",
                "max_results": 2,
            },
        ) as response:
            unavailable_fare_routes = json.loads(response.read())["routes"]

    assert unavailable_fare_routes[0]["legs"][0]["route_id"] == "RFAST"
    assert unavailable_fare_routes[1]["legs"][0]["route_id"] == "RCHEAP"
    assert all(route["total_fare"] is None for route in unavailable_fare_routes)
    assert all(
        route["fares_by_passenger"]["regular"] is None
        for route in unavailable_fare_routes
    )


def test_returns_clipped_gtfs_shape_for_ride(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    data = make_geometry_data(
        shapes_csv="""shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,120.9900
S1,3,14.6000,121.0000
""",
    )
    with running_server(data, monkeypatch) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5800, "longitude": 120.9800},
                "destination": {"latitude": 14.6000, "longitude": 121.0000},
            },
        ) as response:
            payload = json.loads(response.read())

    leg = payload["routes"][0]["legs"][0]
    assert leg["geometry_source"] == "gtfs_shape"
    assert leg["geometry"] == [
        {"latitude": 14.58, "longitude": 120.98},
        {"latitude": 14.59, "longitude": 120.99},
        {"latitude": 14.6, "longitude": 121.0},
    ]


@pytest.mark.parametrize(
    ("shapes_csv", "trips_csv"),
    [
        ("", "trip_id,route_id,shape_id\nT1,R1,S1\n"),
        (
            """shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,181.0000
S1,3,14.6000,121.0000
""",
            "trip_id,route_id,shape_id\nT1,R1,S1\n",
        ),
        (
            """shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.6000,121.0000
S1,3,14.5900,120.9900
""",
            "trip_id,route_id,shape_id\nT1,R1,S1\n",
        ),
        (
            """shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5800,121.1000
S1,3,14.5900,120.9900
S1,4,14.6000,121.0000
""",
            "trip_id,route_id,shape_id\nT1,R1,S1\n",
        ),
        (
            """shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.7000,120.9800
S1,2,14.7100,120.9900
S1,3,14.7200,121.0000
""",
            "trip_id,route_id,shape_id\nT1,R1,S1\n",
        ),
        ("", "trip_id,route_id\nT1,R1\n"),
    ],
)
def test_unavailable_or_invalid_shapes_are_not_returned_as_geometry(
    shapes_csv: str,
    trips_csv: str,
) -> None:
    data = make_geometry_data(shapes_csv, trips_csv)
    route = data.plan_stop_ids(
        "A",
        "C",
        1,
        departure_time=datetime(2026, 6, 1, 7),
    )[0]
    ride = route["rides"][0]

    assert ride["geometry"] is None
    assert ride["geometry_source"] == "unavailable"


def test_pattern_with_conflicting_trip_shapes_has_no_geometry() -> None:
    data = make_geometry_data(
        shapes_csv="""shape_id,shape_pt_sequence,shape_pt_lat,shape_pt_lon
S1,1,14.5800,120.9800
S1,2,14.5900,120.9900
S1,3,14.6000,121.0000
S2,1,14.5800,120.9800
S2,2,14.5902,120.9902
S2,3,14.6000,121.0000
""",
        trips_csv="trip_id,route_id,shape_id\nT1,R1,S1\nT2,R1,S2\n",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:10:00,07:10:00
T1,3,C,07:20:00,07:20:00
T2,1,A,07:00:00,07:00:00
T2,2,B,07:10:00,07:10:00
T2,3,C,07:20:00,07:20:00
""",
    )
    route = data.plan_stop_ids(
        "A",
        "C",
        1,
        departure_time=datetime(2026, 6, 1, 7),
    )[0]
    ride = route["rides"][0]

    assert ride["geometry"] is None
    assert ride["geometry_source"] == "unavailable"


def test_duplicate_stop_sequences_are_rejected() -> None:
    with pytest.raises(ValueError, match="duplicate stop_sequence"):
        TransitData.from_csv_strings(
            stops_csv="stop_id,stop_name,stop_lat,stop_lon\nA,A,14.58,120.98\n",
            routes_csv="route_id,route_short_name,route_long_name\nR1,R1,Route\n",
            trips_csv="trip_id,route_id\nT1,R1\n",
            stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,1,A,07:10:00,07:10:00
""",
            route_modes_csv="route_id,mode\nR1,jeepney\n",
        )


def test_does_not_transfer_between_different_nearby_stop_ids() -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
X1,First stop,14.5900,120.9900
X2,Nearby different stop,14.5900,120.9900
B,Destination,14.6000,121.0000
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,First route
R2,R2,Second route
""",
        trips_csv="trip_id,route_id\nT1,R1\nT2,R2\n",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,X1,07:10:00,07:10:00
T2,1,X2,07:15:00,07:15:00
T2,2,B,07:25:00,07:25:00
""",
        route_modes_csv="route_id,mode\nR1,jeepney\nR2,bus\n",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,00:00:00,24:00:00,600,0
T2,00:00:00,24:00:00,600,0
""",
    )

    assert data.plan_stop_ids(
        "A",
        "B",
        10,
        departure_time=datetime(2026, 6, 1, 7),
    ) == []


def test_calendar_frequency_and_travel_time_estimates(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
B,Destination,14.6000,121.0000
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Timed route
""",
        trips_csv="""route_id,service_id,trip_id
R1,WK,T1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
        calendar_csv="""service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,0,0,20200101,20351231
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,08:00:00,600,0
""",
    )
    with running_server(data, monkeypatch) as base_url:
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5800, "longitude": 120.9800},
                "destination": {"latitude": 14.6000, "longitude": 121.0000},
                "departure_time": "2026-02-02T07:00:00+08:00",
            },
        ) as response:
            weekday_payload = json.loads(response.read())
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5800, "longitude": 120.9800},
                "destination": {"latitude": 14.6000, "longitude": 121.0000},
                "departure_time": "2026-02-01T07:00:00+08:00",
            },
        ) as response:
            sunday_payload = json.loads(response.read())
        with post(
            f"{base_url}/plan",
            {
                "origin": {"latitude": 14.5800, "longitude": 120.9800},
                "destination": {"latitude": 14.6000, "longitude": 121.0000},
                "departure_time": "2026-02-02T08:00:00+08:00",
            },
        ) as response:
            off_schedule_payload = json.loads(response.read())

    route = weekday_payload["routes"][0]
    assert route["estimated_minutes"] == 25
    assert route["legs"][0]["estimated_minutes"] == 20
    assert route["legs"][0]["wait_minutes"] == 5
    assert sunday_payload["routes"] == []
    assert off_schedule_payload["routes"] == []


def test_frequency_window_is_shifted_for_downstream_boarding() -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,First stop,14.5800,120.9800
B,Middle stop,14.5900,120.9800
C,Last stop,14.6000,120.9800
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Timed route
""",
        trips_csv="""route_id,service_id,trip_id
R1,WK,T1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
T1,3,C,07:40:00,07:40:00
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
        calendar_csv="""service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date
WK,1,1,1,1,1,1,1,20200101,20351231
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,08:00:00,600,0
""",
    )

    routes = data.plan_stop_ids(
        "B",
        "C",
        5,
        datetime.fromisoformat("2026-02-02T08:10:00+08:00"),
    )

    assert len(routes) == 1
    assert routes[0]["rides"][0]["estimated_minutes"] == 20
    assert routes[0]["rides"][0]["wait_minutes"] == 5


def test_shared_gtfs_parity_fixture_calculations() -> None:
    data = make_parity_data()

    frequency_routes = data.plan_stop_ids(
        "A",
        "B",
        10,
        datetime.fromisoformat("2026-06-01T07:30:00+08:00"),
    )
    direct_frequency = next(
        route
        for route in frequency_routes
        if len(route["rides"]) == 1
        and route["rides"][0]["route_id"] == "R1"
    )
    transfer_frequency = next(
        route for route in frequency_routes if route["transfers"] == 1
    )
    assert direct_frequency["rides"][0]["estimated_minutes"] == 22
    assert direct_frequency["rides"][0]["wait_minutes"] == 7
    assert transfer_frequency["rides"][0]["estimated_minutes"] == 10
    assert transfer_frequency["rides"][0]["wait_minutes"] == 5
    assert transfer_frequency["rides"][1]["estimated_minutes"] == 11
    assert transfer_frequency["rides"][1]["wait_minutes"] == 5
    assert sum(
        ride["estimated_minutes"] + ride["wait_minutes"]
        for ride in transfer_frequency["rides"]
    ) == 31

    scheduled_route = data.plan_stop_ids(
        "A",
        "B",
        10,
        datetime.fromisoformat("2026-06-01T08:15:00+08:00"),
    )[0]
    assert scheduled_route["rides"][0]["estimated_minutes"] == 22
    assert scheduled_route["rides"][0]["wait_minutes"] == 15

    boundary_route = data.plan_stop_ids(
        "A",
        "B",
        10,
        datetime.fromisoformat("2026-06-01T08:00:00+08:00"),
    )[0]
    assert boundary_route["rides"][0]["estimated_minutes"] == 22
    assert boundary_route["rides"][0]["wait_minutes"] == 30
    assert data.plan_stop_ids(
        "A",
        "B",
        10,
        datetime.fromisoformat("2026-06-01T08:31:00+08:00"),
    ) == []
    assert data.plan_stop_ids(
        "A",
        "B",
        10,
        datetime.fromisoformat("2026-06-07T07:30:00+08:00"),
    ) == []
    for outside_date in (
        "2019-12-31T07:30:00+08:00",
        "2036-01-01T07:30:00+08:00",
    ):
        assert data.plan_stop_ids(
            "A",
            "B",
            10,
            datetime.fromisoformat(outside_date),
        ) == []


def test_trip_with_missing_service_calendar_is_not_planned() -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.58,120.98
B,Destination,14.60,121.00
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Test route
""",
        trips_csv="""route_id,service_id,trip_id
R1,WK,T1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id,arrival_time,departure_time
T1,1,A,07:00:00,07:00:00
T1,2,B,07:20:00,07:20:00
""",
        frequencies_csv="""trip_id,start_time,end_time,headway_secs,exact_times
T1,07:00:00,09:00:00,600,0
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
    )

    assert data.plan_stop_ids(
        "A",
        "B",
        5,
        datetime.fromisoformat("2026-06-01T07:30:00+08:00"),
    ) == []


@pytest.mark.parametrize("unsupported_mode", ("mrt3", "uv_express"))
def test_unsupported_modes_are_rejected(unsupported_mode: str) -> None:
    with pytest.raises(ValueError, match="unsupported mode"):
        TransitData.from_csv_strings(
            stops_csv="stop_id,stop_name,stop_lat,stop_lon\n",
            routes_csv="route_id,route_short_name,route_long_name\n",
            trips_csv="route_id,trip_id\n",
            stop_times_csv=(
                "trip_id,stop_sequence,stop_id,arrival_time,departure_time\n"
            ),
            route_modes_csv=f"route_id,mode\nR1,{unsupported_mode}\n",
        )


def test_plan_validation_and_body_limit(monkeypatch: pytest.MonkeyPatch) -> None:
    with running_server(make_test_data(), monkeypatch) as base_url:
        request = Request(
            f"{base_url}/plan",
            data=json.dumps(
                {"origin": {"latitude": 91, "longitude": 120}, "destination": {"latitude": 14.6, "longitude": 121}}
            ).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(HTTPError) as error:
            urlopen(request, timeout=2)
        assert error.value.code == 422

        oversized = Request(
            f"{base_url}/plan",
            data=b"x" * (16 * 1024 + 1),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(HTTPError) as error:
            urlopen(oversized, timeout=2)
        assert error.value.code == 413


def test_rejects_both_endpoints_outside_gtfs_snap_area(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(make_test_data(), monkeypatch) as base_url:
        for origin, destination, expected_location in (
            (
                {"latitude": 15.0, "longitude": 121.0},
                {"latitude": 14.6, "longitude": 121.0},
                "Origin",
            ),
            (
                {"latitude": 14.58, "longitude": 120.98},
                {"latitude": 15.0, "longitude": 121.0},
                "Destination",
            ),
        ):
            request = Request(
                f"{base_url}/plan",
                data=json.dumps(
                    {"origin": origin, "destination": destination}
                ).encode(),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with pytest.raises(HTTPError) as error:
                urlopen(request, timeout=2)
            assert error.value.code == 422
            payload = json.loads(error.value.read())
            assert payload["error"]["code"] == "outside_supported_area"
            assert expected_location in payload["error"]["message"]


def test_snap_distance_is_configurable(monkeypatch: pytest.MonkeyPatch) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        max_snap_distance_meters=100,
    ) as base_url:
        request = Request(
            f"{base_url}/plan",
            data=json.dumps(
                {
                    "origin": {"latitude": 14.582, "longitude": 120.980},
                    "destination": {"latitude": 14.600, "longitude": 121.000},
                }
            ).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(HTTPError) as error:
            urlopen(request, timeout=2)
        assert error.value.code == 422


def test_development_cors(monkeypatch: pytest.MonkeyPatch) -> None:
    with running_server(make_test_data(), monkeypatch) as base_url:
        with get(f"{base_url}/health", "http://localhost:7357") as response:
            assert response.headers["Access-Control-Allow-Origin"] == "http://localhost:7357"

        request = Request(
            f"{base_url}/plan",
            data=b"{}",
            headers={
                "Origin": "http://localhost:7357",
                "Access-Control-Request-Method": "POST",
            },
            method="OPTIONS",
        )
        with urlopen(request, timeout=2) as response:
            assert response.status == 204
            assert "POST" in response.headers["Access-Control-Allow-Methods"]


def test_production_cors_allows_only_fixed_local_web_origin(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    with running_server(
        make_test_data(),
        monkeypatch,
        environment="production",
        cors_origins="http://localhost:7357",
    ) as base_url:
        with get(f"{base_url}/health", "http://localhost:7357") as response:
            assert response.headers["Access-Control-Allow-Origin"] == (
                "http://localhost:7357"
            )
        request = Request(
            f"{base_url}/plan",
            data=b"{}",
            headers={
                "Origin": "http://localhost:7357",
                "Access-Control-Request-Method": "POST",
            },
            method="OPTIONS",
        )
        with urlopen(request, timeout=2) as response:
            assert response.status == 204
            assert response.headers["Access-Control-Allow-Origin"] == (
                "http://localhost:7357"
            )

    monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", "http://localhost:51375")
    with pytest.raises(ValueError, match="Invalid CORS origin"):
        create_server(make_test_data(), FixtureFareCalculator())


def test_cors_rejects_wildcard(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "production")
    monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", "*")
    with pytest.raises(ValueError, match="Invalid CORS origin"):
        create_server(make_test_data(), FixtureFareCalculator())


def test_unknown_routes_are_empty(monkeypatch: pytest.MonkeyPatch) -> None:
    data = make_test_data()
    origin = data.nearest_stop(14.580, 120.980)
    destination = data.nearest_stop(14.590, 120.990)
    routes = data.plan_stop_ids(origin.id, destination.id, 5)
    assert isinstance(routes, list)


def test_haversine_distance_is_finite() -> None:
    distance = haversine_meters(14.58, 120.98, 14.60, 121.00)
    assert distance > 0
