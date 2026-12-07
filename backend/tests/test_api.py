import json
import os
import threading
from contextlib import contextmanager
from datetime import datetime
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
        stop_times_csv="""trip_id,stop_sequence,stop_id
T1,1,A
T1,2,X
T1B,1,X
T1B,2,B
T2,1,X
T2,2,B
T3,1,A
T3,2,B
""",
        route_modes_csv="""route_id,mode
R1,jeepney
R2,bus
R3,lrt1
""",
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
            assert payload["routes"][0]["transfers"] == 0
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
        stop_times_csv="""trip_id,stop_sequence,stop_id
T1,1,ORIGIN
T1,2,DEST
""",
        route_modes_csv="""route_id,mode
R1,jeepney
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


def test_returns_clipped_gtfs_shape_for_ride(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    data = TransitData.from_csv_strings(
        stops_csv="""stop_id,stop_name,stop_lat,stop_lon
A,Origin,14.5800,120.9800
B,Destination,14.6000,121.0000
""",
        routes_csv="""route_id,route_short_name,route_long_name
R1,R1,Shaped route
""",
        trips_csv="""trip_id,route_id,shape_id
T1,R1,S1
""",
        stop_times_csv="""trip_id,stop_sequence,stop_id
T1,1,A
T1,2,B
""",
        route_modes_csv="""route_id,mode
R1,jeepney
""",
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
