from __future__ import annotations

import json
from pathlib import Path

import pytest

from app.main import FareCalculator, TransitData, _load_route_modes_from_rows
from fare_reference import quote as reference_quote


ROOT = Path(__file__).resolve().parents[2]
CONFIG_PATH = ROOT / "docs" / "data" / "reference" / "fare_config.json"
SHARED_FIXTURE = ROOT / "test" / "fixtures" / "fare_matrix" / "cases.json"
TABLE_RANGES = {
    "ordinary_pub": 60,
    "aircon_pub": 60,
    "traditional_puj": 50,
    "modern_electric_puj": 50,
}
PUBLISHED_TABLES = json.loads(
    (Path(__file__).resolve().parent / "fixtures" / "published_fare_tables.json")
    .read_text(encoding="utf-8")
)["rows"]


@pytest.fixture(scope="module")
def calculator() -> FareCalculator:
    return FareCalculator(CONFIG_PATH)


@pytest.fixture(scope="module")
def shared_cases() -> list[dict[str, object]]:
    return json.loads(SHARED_FIXTURE.read_text(encoding="utf-8"))["cases"]


@pytest.mark.parametrize(("fare_class", "last_km"), TABLE_RANGES.items())
def test_every_published_table_row_matches_reference_and_backend(
    calculator: FareCalculator, fare_class: str, last_km: int
) -> None:
    rows = PUBLISHED_TABLES[fare_class]
    assert len(rows["regular_cents"]) == last_km
    assert len(rows["discounted_cents"]) == last_km
    for index, distance_km in enumerate(range(1, last_km + 1)):
        published = {
            "regular": rows["regular_cents"][index] / 100,
            "discounted": rows["discounted_cents"][index] / 100,
        }
        reference = reference_quote(fare_class, distance_km)
        backend = calculator.quote_distance(fare_class, distance_km)

        assert reference is not None
        assert reference["regular"] == published["regular"], (
            fare_class,
            distance_km,
            "regular",
        )
        assert reference["student"] == published["discounted"], (
            fare_class,
            distance_km,
            "discounted",
        )
        assert backend is not None
        assert backend["regular"] == published["regular"], (
            fare_class,
            distance_km,
            "backend regular",
        )
        for passenger in ("student", "senior", "pwd"):
            assert backend[passenger] == published["discounted"], (
                fare_class,
                distance_km,
                passenger,
            )


def test_shared_python_fixture_matches_reference_and_backend(
    calculator: FareCalculator, shared_cases: list[dict[str, object]]
) -> None:
    for case in shared_cases:
        fare_class = case["fare_class"]
        distance = case["distance_km"]
        expected = case["fares"]
        reference = reference_quote(fare_class, distance)
        backend = calculator.quote_distance(fare_class, distance)
        assert reference == expected, case
        if case.get("reference_only") is True:
            assert backend is None, case
            continue
        if expected is None:
            assert backend is None, case
            continue
        assert backend is not None, case
        for passenger, amount in expected.items():
            assert backend[passenger] == amount, (case, passenger)


@pytest.mark.parametrize(
    ("fare_class", "maximum"),
    [
        ("ordinary_pub", 60),
        ("aircon_pub", 60),
        ("traditional_puj", 50),
        ("modern_electric_puj", 50),
    ],
)
def test_table_distance_limits_are_not_extrapolated(
    calculator: FareCalculator, fare_class: str, maximum: int
) -> None:
    assert calculator.quote_distance(fare_class, maximum) is not None
    assert calculator.quote_distance(fare_class, maximum + 1) is None


@pytest.mark.parametrize(
    "invalid_distance",
    [
        None,
        0,
        -1,
        0.5,
        5.00000000001,
        True,
        float("nan"),
        float("inf"),
        10**9,
        "not-a-distance",
    ],
)
def test_invalid_or_partial_distances_are_unavailable(
    calculator: FareCalculator, invalid_distance: object
) -> None:
    assert calculator.quote_distance("ordinary_pub", invalid_distance) is None
    assert reference_quote("ordinary_pub", invalid_distance) is None


def test_unknown_classification_is_unavailable_without_fallback(
    calculator: FareCalculator,
) -> None:
    assert calculator.quote_distance(None, 5) is None
    assert calculator.quote_distance("unclassified_jeepney", 5) is None
    assert reference_quote(None, 5) is None


@pytest.mark.parametrize(
    ("fare_class", "distance", "expected_regular", "expected_discounted"),
    [
        ("traditional_uv_express", 1, 2.60, 2.08),
        ("traditional_uv_express", 5, 13.00, 10.40),
        ("modern_uv_express", 1, 3.00, 2.40),
        ("modern_uv_express", 5, 15.00, 12.00),
    ],
)
def test_uv_express_per_km_values_are_reference_only(
    calculator: FareCalculator,
    fare_class: str,
    distance: int,
    expected_regular: float,
    expected_discounted: float,
) -> None:
    backend = calculator.quote_distance(fare_class, distance)
    reference = reference_quote(fare_class, distance)
    assert reference is not None
    assert backend is None
    assert reference["regular"] == expected_regular
    assert reference["student"] == expected_discounted


def test_unknown_passenger_name_is_not_a_supported_discount_category() -> None:
    reference = reference_quote("ordinary_pub", 5)
    assert reference is not None
    assert set(reference) == {"regular", "student", "senior", "pwd"}


def test_uv_configuration_is_reference_only_and_has_no_invented_minimum() -> None:
    config = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    categories = config["fare_categories"]
    for fare_class in ("traditional_uv_express", "modern_uv_express"):
        rule = categories[fare_class]
        assert rule["base_fare"] is None
        assert rule["base_distance_km"] is None
        assert rule["rounding_increment"] is None
        assert rule["routing_status"].startswith("not_integrated")
        assert "unverified" in rule["verification_status"]


def test_uv_express_cannot_be_added_to_gtfs_route_modes() -> None:
    with pytest.raises(ValueError, match="unsupported fare_class"):
        _load_route_modes_from_rows(
            [
                {
                    "route_id": "UV1",
                    "mode": "jeepney",
                    "fare_class": "traditional_uv_express",
                }
            ]
        )


def test_route_mode_metadata_keeps_unknown_classes_explicit() -> None:
    metadata = _load_route_modes_from_rows(
        [
            {"route_id": "J1", "mode": "jeepney", "fare_class": ""},
            {
                "route_id": "J2",
                "mode": "jeepney",
                "fare_class": "modern_electric_puj",
            },
        ]
    )
    assert metadata["J1"].fare_class is None
    assert metadata["J2"].fare_class == "modern_electric_puj"
    with pytest.raises(ValueError, match="incompatible with its mode"):
        _load_route_modes_from_rows(
            [
                {
                    "route_id": "B1",
                    "mode": "bus",
                    "fare_class": "traditional_puj",
                }
            ]
        )


def test_existing_road_routes_remain_unclassified() -> None:
    data = TransitData.load()
    road_routes = [
        route
        for route in data.routes.values()
        if route.mode in ("bus", "jeepney")
    ]
    assert road_routes
    assert all(route.fare_class is None for route in road_routes)
