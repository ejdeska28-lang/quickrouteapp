import pytest
from fastapi.testclient import TestClient
from sqlalchemy import func, select

from app.database import JeepneyRouteSegment, LrtStation
from app.main import TransitData, app, create_app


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


def test_health_and_stop_search() -> None:
    client = TestClient(create_app(make_test_data()))

    assert client.get("/health").json() == {"status": "ok"}
    response = client.get("/api/v1/stops", params={"q": "origin"})

    assert response.status_code == 200
    assert response.json()[0]["id"] == "A"
    assert response.json()[0]["latitude"] == 14.58


def test_route_plan_returns_direct_before_one_transfer() -> None:
    client = TestClient(create_app(make_test_data()))
    response = client.post(
        "/api/v1/routes/plan",
        json={"origin_stop_id": "A", "destination_stop_id": "B"},
    )

    assert response.status_code == 200
    itinerary = response.json()[0]
    assert itinerary["transfers"] == 0
    assert itinerary["rides"][0]["mode"] == "lrt1"
    assert itinerary["rides"][0]["boarding_stop"]["name"] == "Origin"
    assert itinerary["rides"][0]["alighting_stop"]["name"] == "Destination"


def test_route_plan_validates_stops_and_limits_results() -> None:
    client = TestClient(create_app(make_test_data()))

    unknown_stop = client.post(
        "/api/v1/routes/plan",
        json={"origin_stop_id": "unknown", "destination_stop_id": "B"},
    )
    invalid_limit = client.get("/api/v1/stops", params={"limit": 500})
    long_query = client.get("/api/v1/stops", params={"q": "x" * 101})
    oversized_body = client.post(
        "/api/v1/routes/plan",
        json={
            "origin_stop_id": "A",
            "destination_stop_id": "B",
            "padding": "x" * (16 * 1024),
        },
    )
    extra_field = client.post(
        "/api/v1/routes/plan",
        json={
            "origin_stop_id": "A",
            "destination_stop_id": "B",
            "debug": "unexpected",
        },
    )

    assert unknown_stop.status_code == 404
    assert invalid_limit.status_code == 422
    assert long_query.status_code == 422
    assert oversized_body.status_code == 413
    assert oversized_body.json() == {"detail": "Request body is too large."}
    assert extra_field.status_code == 422


def test_bundled_gtfs_is_available_through_the_api() -> None:
    client = TestClient(app)
    origin_response = client.get(
        "/api/v1/stops", params={"q": "Vito Cruz", "limit": 50}
    )
    destination_response = client.get(
        "/api/v1/stops", params={"q": "R. Papa", "limit": 50}
    )
    origin = next(
        stop for stop in origin_response.json() if stop["name"] == "Vito Cruz LRT"
    )
    destination = next(
        stop for stop in destination_response.json() if stop["name"] == "R. Papa LRT"
    )

    route_response = client.post(
        "/api/v1/routes/plan",
        json={
            "origin_stop_id": origin["id"],
            "destination_stop_id": destination["id"],
        },
    )

    assert route_response.status_code == 200
    assert route_response.json()[0]["rides"][0]["mode"] == "lrt1"


def test_development_cors_allows_exact_origin_and_preflight(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "development")
    monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    client = TestClient(create_app(make_test_data()))

    response = client.options(
        "/api/v1/routes/plan",
        headers={
            "Origin": "http://localhost:7357",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )

    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == (
        "http://localhost:7357"
    )
    assert "POST" in response.headers["access-control-allow-methods"]
    assert "access-control-allow-credentials" not in response.headers


def test_development_cors_allows_flutter_web_port_55500(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "development")
    monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    client = TestClient(create_app(make_test_data()))

    response = client.get(
        "/api/v1/stops",
        headers={"Origin": "http://localhost:55500"},
    )

    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == (
        "http://localhost:55500"
    )


def test_development_cors_does_not_grant_unapproved_origin(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "development")
    monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    client = TestClient(create_app(make_test_data()))

    response = client.get(
        "/health", headers={"Origin": "https://unapproved.invalid"}
    )

    assert response.status_code == 200
    assert "access-control-allow-origin" not in response.headers


def test_production_cors_is_empty_until_origins_are_configured(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "production")
    monkeypatch.delenv("QUICKROUTE_CORS_ORIGINS", raising=False)
    client = TestClient(create_app(make_test_data()))

    response = client.get(
        "/health", headers={"Origin": "https://frontend.invalid"}
    )

    assert response.status_code == 200
    assert "access-control-allow-origin" not in response.headers
    assert client.get("/docs").status_code == 404


def test_production_allows_configured_https_origin(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "production")
    monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", "https://frontend.invalid")
    client = TestClient(create_app(make_test_data()))

    response = client.options(
        "/api/v1/routes/plan",
        headers={
            "Origin": "https://frontend.invalid",
            "Access-Control-Request-Method": "POST",
            "Access-Control-Request-Headers": "content-type",
        },
    )

    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == (
        "https://frontend.invalid"
    )
    assert "access-control-allow-credentials" not in response.headers


def test_production_rejects_http_cors_origins(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "production")
    monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", "http://localhost:7357")

    with pytest.raises(ValueError, match="must use HTTPS"):
        create_app(make_test_data())


def test_cors_rejects_wildcard_origins(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("QUICKROUTE_ENV", "production")
    monkeypatch.setenv("QUICKROUTE_CORS_ORIGINS", "*")

    with pytest.raises(ValueError, match="Wildcard"):
        create_app(make_test_data())


def test_unexpected_api_errors_do_not_return_tracebacks() -> None:
    class BrokenData:
        def search_stops(
            self, query: str, limit: int, offset: int
        ) -> list[object]:
            raise RuntimeError("internal secret detail")

    client = TestClient(
        create_app(BrokenData()), raise_server_exceptions=False
    )
    response = client.get("/api/v1/stops")

    assert response.status_code == 500
    assert response.text == "Internal Server Error"
    assert "internal secret detail" not in response.text


def test_database_api_seeds_and_serves_transit_data() -> None:
    client = TestClient(
        create_app(make_test_data(), database_url="sqlite://")
    )
    with client:
        health = client.get("/api/health")
        locations = client.get("/api/locations", params={"limit": 2})
        search = client.get("/api/locations/search", params={"q": "origin"})
        empty_search = client.get("/api/locations/search", params={"q": "   "})
        jeepney_routes = client.get("/api/routes/jeepneys")
        lrt_lines = client.get("/api/routes/lrt")
        nearby_stations = client.get(
            "/api/stations/nearby",
            params={"latitude": 14.58, "longitude": 120.98},
        )
        invalid_nearby = client.get(
            "/api/stations/nearby",
            params={"latitude": 91, "longitude": 120.98},
        )

        assert health.status_code == 200
        assert health.json() == {"status": "ok", "database": "connected"}
        assert len(locations.json()) == 2
        assert locations.json()[0]["data_vintage"] == "2013-2015"
        assert [location["id"] for location in search.json()] == ["A"]
        assert empty_search.status_code == 422
        assert [route["id"] for route in jeepney_routes.json()] == ["R1"]
        assert [line["id"] for line in lrt_lines.json()] == ["lrt1"]
        assert nearby_stations.json()[0]["id"] == "A"
        assert nearby_stations.json()[0]["distance_meters"] == 0
        assert invalid_nearby.status_code == 422

        database = client.app.state.database
        with database.session_factory() as session:
            segment_count = session.scalar(
                select(func.count()).select_from(JeepneyRouteSegment)
            )
            station_count = session.scalar(
                select(func.count()).select_from(LrtStation)
            )
        assert segment_count == 2
        assert station_count == 2


def test_database_endpoints_report_unconfigured_database() -> None:
    client = TestClient(create_app(make_test_data(), database_url=""))

    assert client.get("/health").status_code == 200
    assert client.get("/api/health").status_code == 503
    assert client.get("/api/locations").status_code == 503


def test_database_url_is_loaded_from_environment(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("DATABASE_URL", "sqlite://")
    client = TestClient(create_app(make_test_data()))
    with client:
        assert client.get("/api/health").json() == {
            "status": "ok",
            "database": "connected",
        }


def test_postgresql_url_uses_psycopg_and_requires_tls_for_remote_hosts() -> None:
    from app.database import normalize_database_url

    remote_url = normalize_database_url(
        "postgresql://db.example.invalid:5432/quickroute"
    )
    assert remote_url.drivername == "postgresql+psycopg"
    assert remote_url.query["sslmode"] == "require"

    with pytest.raises(ValueError, match="must use TLS"):
        normalize_database_url(
            "postgresql://db.example.invalid:5432/quickroute?sslmode=disable"
        )
