"""Independent fare reference based only on the supplied LTFRB fare guides."""

from __future__ import annotations

from decimal import Decimal, InvalidOperation


_RULES = {
    "ordinary_pub": (1500, 5, 249, 1200, 199, 25, 60),
    "aircon_pub": (1800, 5, 298, 1440, 238, 25, 60),
    "traditional_puj": (1400, 4, 200, 1120, 160, 25, 50),
    "modern_electric_puj": (1700, 4, 240, 1360, 192, 25, 50),
    "traditional_uv_express": (None, None, 260, None, 208, None, None),
    "modern_uv_express": (None, None, 300, None, 240, None, None),
}


def quote(fare_class: str | None, distance_km: object) -> dict[str, int | float] | None:
    if fare_class not in _RULES:
        return None
    if isinstance(distance_km, bool) or not isinstance(
        distance_km, (int, float, Decimal)
    ):
        return None
    try:
        distance = Decimal(str(distance_km))
    except (InvalidOperation, ValueError):
        return None
    if not distance.is_finite() or distance <= 0:
        return None
    if distance != distance.to_integral_value():
        return None

    base_cents, base_km, regular_rate, discounted_base, discounted_rate, step, maximum = (
        _RULES[fare_class]
    )
    km = int(distance)
    if maximum is not None and km > maximum:
        return None

    if base_cents is None:
        regular_cents = regular_rate * km
        discounted_cents = discounted_rate * km
    else:
        extra_km = max(0, km - base_km)
        regular_cents = base_cents + extra_km * regular_rate
        discounted_cents = discounted_base + extra_km * discounted_rate
        regular_cents = ((regular_cents + step // 2) // step) * step
        discounted_cents = ((discounted_cents + step // 2) // step) * step

    regular = regular_cents / 100
    discounted = discounted_cents / 100
    return {
        "regular": regular,
        "student": discounted,
        "senior": discounted,
        "pwd": discounted,
    }


