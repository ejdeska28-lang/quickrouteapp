import json
from io import BytesIO
from types import SimpleNamespace
from urllib.error import URLError

import pytest

from app.main import (
    MAX_SHAPE_STOP_DISTANCE_METERS,
    FareCalculator,
    RoadDistanceProvider,
    Stop,
    _sum_known_fares,
    haversine_meters,
)


def _ride(
    *,
    mode: str = "jeepney",
    fare_class: str | None = "traditional_puj",
    stops: tuple[Stop, ...] | None = None,
    geometry: tuple[tuple[float, float], ...] = (),
    geometry_source: str = "unavailable",
) -> SimpleNamespace:
    return SimpleNamespace(
        route=SimpleNamespace(mode=mode, fare_class=fare_class),
        stops=stops
        or (
            Stop("A", "A", 14.58, 120.98),
            Stop("B", "B", 14.60, 121.00),
        ),
        geometry=geometry,
        geometry_source=geometry_source,
    )


def _osrm_response(
    stops: tuple[Stop, ...],
    distance: object = 4000,
    snapped_locations: list[list[float]] | None = None,
) -> bytes:
    if snapped_locations is None:
        snapped_locations = [
            [stop.longitude, stop.latitude] for stop in stops
        ]
    return json.dumps(
        {
            "code": "Ok",
            "routes": [{"distance": distance}],
            "waypoints": [
                {"location": location} for location in snapped_locations
            ],
        }
    ).encode()


def _mock_urlopen(monkeypatch, response: bytes, calls: list[tuple[str, float]]):
    def fake_urlopen(request, timeout):
        calls.append((request.full_url, timeout))
        return BytesIO(response)

    monkeypatch.setattr("app.main.urlopen", fake_urlopen)


class FixedDistanceProvider:
    def __init__(
        self,
        meters: object,
        source: str = "historical_gtfs_shape",
        status: str = "available",
    ) -> None:
        self._estimate = SimpleNamespace(
            meters=meters,
            source=source,
            status=status,
        )

    def distance_for_ride(self, ride):
        return self._estimate


def test_uses_matching_historical_gtfs_shape_before_osrm(monkeypatch) -> None:
    ride = _ride(
        geometry=((14.58, 120.98), (14.59, 120.99), (14.60, 121.00)),
        geometry_source="gtfs_shape",
    )
    calculator = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    )

    def fail_if_called(*args, **kwargs):
        raise AssertionError("OSRM should not be called for a usable GTFS shape.")

    monkeypatch.setattr("app.main.urlopen", fail_if_called)
    quote = calculator.quote(ride)

    assert quote is not None
    assert quote["distance_source"] == "historical_gtfs_shape"
    assert quote["distance_status"] == "available"
    assert quote["fare_status"] == "unavailable_fractional_kilometer_rule"
    assert "historical GTFS shape" in quote["distance_note"]


def test_shape_distance_is_measured_along_the_matched_ride_segment() -> None:
    geometry = (
        (14.58, 120.98),
        (14.585, 120.985),
        (14.59, 120.99),
    )
    ride = _ride(geometry=geometry, geometry_source="gtfs_shape")

    estimate = RoadDistanceProvider().distance_for_ride(ride)

    expected = sum(
        haversine_meters(first[0], first[1], second[0], second[1])
        for first, second in zip(geometry, geometry[1:])
    )
    assert estimate.source == "historical_gtfs_shape"
    assert estimate.meters == pytest.approx(expected)


def test_osrm_fallback_requests_ordered_transit_stop_waypoints(monkeypatch) -> None:
    stops = (
        Stop("A", "A", 14.58, 120.98),
        Stop("X", "X", 14.59, 120.99),
        Stop("B", "B", 14.60, 121.00),
    )
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(stops), calls)

    estimate = RoadDistanceProvider("https://routing.test").distance_for_ride(
        _ride(stops=stops)
    )

    assert estimate.meters == 4000
    assert estimate.source == "osrm_driving_approximation"
    assert calls[0][0].startswith(
        "https://routing.test/route/v1/driving/"
        "120.9800000,14.5800000;120.9900000,14.5900000;"
        "121.0000000,14.6000000?"
    )
    assert calls[0][1] == 5


def test_unknown_class_range_uses_osrm_source_metadata(monkeypatch) -> None:
    ride = _ride(fare_class=None)
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(ride.stops, 4500), calls)
    calculator = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    )

    fare_range = calculator.fare_range_for_ride(ride, calculator.quote(ride))

    assert fare_range["status"] == "provisional"
    assert fare_range["distance_source"] == "osrm_driving_approximation"
    assert fare_range["distance_status"] == "available"
    assert "actual bus or jeepney route" in fare_range["note"]
    assert len(calls) == 1


def test_osrm_distance_can_quote_known_classified_vehicle_fare(monkeypatch) -> None:
    stops = _ride().stops
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(stops, distance=4000), calls)
    calculator = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    )

    quote = calculator.quote(_ride(stops=stops))

    assert quote is not None
    assert quote["regular"] == 14.0
    assert quote["student"] == 11.25
    assert quote["distance_source"] == "osrm_driving_approximation"
    assert quote["distance_status"] == "available"
    assert quote["fare_status"] == "available"
    assert "may differ from the actual bus or jeepney route" in quote[
        "distance_note"
    ]


def test_rejects_osrm_waypoint_snapped_beyond_existing_shape_threshold(
    monkeypatch,
) -> None:
    stops = _ride().stops
    snapped = [
        [stops[0].longitude, stops[0].latitude],
        [stops[1].longitude + 0.003, stops[1].latitude],
    ]
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(stops, snapped_locations=snapped), calls)

    estimate = RoadDistanceProvider("https://routing.test").distance_for_ride(
        _ride(stops=stops)
    )

    assert estimate.meters is None
    assert estimate.source == "unavailable"
    assert estimate.status == "waypoint_snap_too_far"
    assert MAX_SHAPE_STOP_DISTANCE_METERS == 200


def test_unknown_vehicle_classification_does_not_request_osrm(monkeypatch) -> None:
    calculator = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    )

    def fail_if_called(*args, **kwargs):
        raise AssertionError("Unknown classifications must not request OSRM.")

    monkeypatch.setattr("app.main.urlopen", fail_if_called)
    quote = calculator.quote(_ride(fare_class=None))

    assert quote is not None
    assert quote["regular"] is None
    assert quote["fare_status"] == "unavailable_unknown_vehicle_classification"


def test_missing_osrm_configuration_leaves_road_fare_unavailable(monkeypatch) -> None:
    monkeypatch.delenv("QUICKROUTE_OSRM_DRIVING_URL", raising=False)
    quote = FareCalculator().quote(_ride())

    assert quote is not None
    assert quote["regular"] is None
    assert quote["distance_source"] == "unavailable"
    assert quote["distance_status"] == "missing_configuration"


@pytest.mark.parametrize(
    ("exception", "expected_status"),
    [
        (TimeoutError("timeout"), "routing_failure"),
        (URLError("unavailable"), "routing_failure"),
    ],
)
def test_osrm_timeout_and_failure_keep_fare_unavailable(
    monkeypatch,
    exception: Exception,
    expected_status: str,
) -> None:
    def fail_urlopen(*args, **kwargs):
        raise exception

    monkeypatch.setattr("app.main.urlopen", fail_urlopen)
    quote = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    ).quote(_ride())

    assert quote is not None
    assert quote["regular"] is None
    assert quote["distance_status"] == expected_status


@pytest.mark.parametrize(
    ("payload", "expected_status"),
    [
        (b"not-json", "invalid_response"),
        (
            json.dumps(
                {
                    "code": "Ok",
                    "routes": [{"distance": -1}],
                    "waypoints": [
                        {"location": [120.98, 14.58]},
                        {"location": [121.0, 14.60]},
                    ],
                }
            ).encode(),
            "invalid_distance",
        ),
        (
            json.dumps(
                {
                    "code": "Ok",
                    "routes": [{"distance": 4000}],
                    "waypoints": [],
                }
            ).encode(),
            "invalid_response",
        ),
    ],
)
def test_invalid_osrm_responses_are_unavailable(
    monkeypatch,
    payload: bytes,
    expected_status: str,
) -> None:
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, payload, calls)

    estimate = RoadDistanceProvider("https://routing.test").distance_for_ride(
        _ride()
    )

    assert estimate.meters is None
    assert estimate.status == expected_status


def test_known_and_unknown_leg_fares_do_not_form_a_partial_total() -> None:
    known_quote = {
        "regular": 20.0,
        "student": 16.0,
        "senior": 16.0,
        "pwd": 16.0,
    }
    unknown_quote = FareCalculator(
        road_distance_provider=RoadDistanceProvider()
    ).quote(_ride(fare_class=None))

    assert unknown_quote is not None
    assert _sum_known_fares([known_quote, unknown_quote], "regular") is None


def test_osrm_successful_distance_is_cached(monkeypatch) -> None:
    stops = _ride().stops
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(stops), calls)
    provider = RoadDistanceProvider("https://routing.test")

    first = provider.distance_for_ride(_ride(stops=stops))
    second = provider.distance_for_ride(_ride(stops=stops))

    assert first == second
    assert first.meters == 4000
    assert len(calls) == 1


def test_invalid_osrm_response_is_not_cached(monkeypatch) -> None:
    stops = _ride().stops
    calls: list[tuple[str, float]] = []
    responses = [b'{"code":"NoRoute"}', _osrm_response(stops)]

    def fake_urlopen(request, timeout):
        calls.append((request.full_url, timeout))
        return BytesIO(responses.pop(0))

    monkeypatch.setattr("app.main.urlopen", fake_urlopen)
    provider = RoadDistanceProvider("https://routing.test")

    first = provider.distance_for_ride(_ride(stops=stops))
    second = provider.distance_for_ride(_ride(stops=stops))

    assert first.meters is None
    assert second.meters == 4000
    assert len(calls) == 2


def test_fractional_kilometer_distance_does_not_invent_fare_rounding(
    monkeypatch,
) -> None:
    stops = _ride().stops
    calls: list[tuple[str, float]] = []
    _mock_urlopen(monkeypatch, _osrm_response(stops, distance=4050), calls)
    quote = FareCalculator(
        road_distance_provider=RoadDistanceProvider("https://routing.test")
    ).quote(_ride(stops=stops))

    assert quote is not None
    assert quote["regular"] is None
    assert quote["fare_status"] == "unavailable_fractional_kilometer_rule"
    assert "do not define fractional-kilometre charging" in quote["distance_note"]


@pytest.mark.parametrize(
    ("mode", "expected_minimum", "expected_maximum", "schedule_ids"),
    [
        (
            "bus",
            15.0,
            18.0,
            ["ordinary_pub", "aircon_pub"],
        ),
        (
            "jeepney",
            14.0,
            19.5,
            ["traditional_puj", "modern_electric_puj"],
        ),
    ],
)
def test_unknown_vehicle_class_gets_provisional_candidate_range(
    mode: str,
    expected_minimum: float,
    expected_maximum: float,
    schedule_ids: list[str],
) -> None:
    ride = _ride(
        mode=mode,
        fare_class=None,
    )
    calculator = FareCalculator(
        road_distance_provider=FixedDistanceProvider(4500)
    )

    quote = calculator.quote(ride)
    fare_range = calculator.fare_range_for_ride(ride, quote)

    assert quote is not None
    assert quote["regular"] is None
    assert fare_range["status"] == "provisional"
    assert fare_range["minimum"] == expected_minimum
    assert fare_range["maximum"] == expected_maximum
    assert fare_range["fractional_distance_method"] == (
        "whole_kilometer_scenario_bracket"
    )
    assert fare_range["distance_source"] == "historical_gtfs_shape"
    assert fare_range["distance_status"] == "available"
    assert [
        scenario["id"]
        for scenario in fare_range["fare_basis"]["scenario_schedules"]
    ] == schedule_ids
    assert all(
        scenario["verification_status"]
        == "verified_against_submitted_document_current_applicability_unverified"
        for scenario in fare_range["fare_basis"]["scenario_schedules"]
    )
    assert fare_range["fare_basis"]["discounts_included"] is False
    assert fare_range["fare_basis"]["discounted_ranges"]["student"]["minimum"] > 0
    assert "not guaranteed to contain the actual fare" in fare_range["note"]
    assert "historical GTFS shape" in fare_range["note"]
    assert fare_range["assumptions"]
    if mode == "bus":
        assert "city-bus eligibility" in fare_range["assumptions"][1]


def test_explicit_vehicle_class_uses_only_its_configured_schedule() -> None:
    ride = _ride(
        mode="bus",
        fare_class="ordinary_pub",
    )
    calculator = FareCalculator(
        road_distance_provider=FixedDistanceProvider(4500)
    )

    fare_range = calculator.fare_range_for_ride(ride, calculator.quote(ride))

    assert fare_range["status"] == "provisional"
    assert fare_range["minimum"] == 15.0
    assert fare_range["maximum"] == 15.0
    assert [
        scenario["id"]
        for scenario in fare_range["fare_basis"]["scenario_schedules"]
    ] == ["ordinary_pub"]


def test_known_different_tariff_bus_service_is_not_given_candidate_range() -> None:
    ride = _ride(mode="bus", fare_class=None)
    ride.route.long_name = "EDSA Carousel"
    calculator = FareCalculator(
        road_distance_provider=FixedDistanceProvider(4500)
    )

    fare_range = calculator.fare_range_for_ride(ride, None)

    assert fare_range["status"] == "unavailable"
    assert fare_range["minimum"] is None
    assert "known_different_tariff_service" in fare_range["availability_reasons"]


def test_missing_candidate_rule_keeps_range_unavailable() -> None:
    ride = _ride(mode="jeepney", fare_class=None)
    calculator = FareCalculator(
        road_distance_provider=FixedDistanceProvider(4500)
    )
    calculator._fare_categories.pop("modern_electric_puj")

    fare_range = calculator.fare_range_for_ride(ride, None)

    assert fare_range["status"] == "unavailable"
    assert fare_range["minimum"] is None
    assert "candidate_fare_rule_missing" in fare_range["availability_reasons"]


@pytest.mark.parametrize(
    ("meters", "expected_reason"),
    [
        (0, "distance_unavailable_or_invalid"),
        (None, "distance_unavailable_or_invalid"),
        (51000, "candidate_fare_rule_does_not_cover_distance"),
    ],
)
def test_invalid_or_out_of_table_distance_has_no_provisional_range(
    meters: object,
    expected_reason: str,
) -> None:
    ride = _ride(mode="jeepney", fare_class=None)
    calculator = FareCalculator(
        road_distance_provider=FixedDistanceProvider(meters)
    )

    fare_range = calculator.fare_range_for_ride(ride, None)

    assert fare_range["status"] == "unavailable"
    assert fare_range["minimum"] is None
    assert expected_reason in fare_range["availability_reasons"]
