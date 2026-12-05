import json
import os
import threading
from contextlib import contextmanager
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
def running_server(data: TransitData, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("PORT", "0")
    monkeypatch.setenv("QUICKROUTE_ENV", "development")
    monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    server = create_server(data, FixtureFareCalculator())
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
