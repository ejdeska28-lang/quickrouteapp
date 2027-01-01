# Transit Backend API

The Phase 2 transit backend uses only the Python standard library and serves
`docs/data/gtfs` plus `docs/data/reference` directly. It is not a database or
Supabase service.

## Endpoints

| Method and path | Purpose |
|---|---|
| `GET /health` | Process health; returns `{"status":"ok"}` |
| `POST /plan` | Plan direct or one-transfer routes from two coordinates |
| `OPTIONS /plan` | CORS preflight |

## Plan request

```json
{
  "origin": {"latitude": 14.580, "longitude": 120.980},
  "destination": {"latitude": 14.600, "longitude": 121.000},
  "max_results": 5,
  "departure_time": "2026-02-02T07:00:00+08:00"
}
```

Coordinates are finite and within latitude/longitude bounds. `max_results`
defaults to 5 and must be from 1 through 10. `departure_time` is an optional
ISO-8601 timestamp; timestamps without an offset are interpreted as Manila
local time. If omitted, the server uses its current Manila time.

## Plan response

The response contains `routes`, snapped `origin_stop` and `destination_stop`,
`data_source`, `feed_vintage`, and `estimate_disclaimer`. Each route contains
`id`, `title`, `transfers`, `estimated_minutes`, `walking_distance_meters`,
`total_fare`, `fares_by_passenger`, `legs`, and GTFS metadata. Fare totals and
per-leg `fare_quote.fares_by_passenger` entries are `null` when the applicable
fare is not known; clients must not display those values as zero. Each leg
includes its own quote source, effective date, and note when available.
Each leg also includes `estimated_minutes` and `wait_minutes`, which are `null`
when no schedule estimate is available. Route duration sums access/egress
walking estimates, ride durations, and scheduled/headway waits; transfer walking
and connection slack are not included. `calendar.txt`, `stop_times.txt`, and
`frequencies.txt` provide service-day validity and time estimates; they are
historical data, not live operations. The feed's calendar dates were extended
during preparation and do not confirm that a route currently operates.
`estimate_disclaimer` explicitly labels routes as historical estimates and
states that current operation is unconfirmed. Official operating-hour
references, where available, are not live departures or service-status data.
For bus and jeepney legs requested between 23:00 and 05:00, the planner may
include a historical ride-duration estimate even when the feed has no active
service window. These legs are marked
`service_status: "late_night_unconfirmed"` and have a `null` wait estimate.
Their route arrival estimate excludes that unknown wait and does not confirm
that a vehicle is operating. Other legs return `service_status: null` when no
special status applies.
`walking_distance_meters` is the straight-line distance from each endpoint to
its snapped stop, summed as an access/egress estimate; it is not pedestrian
route geometry.
Each leg also has `geometry` and `geometry_source`. `geometry` is `null` and
the source is `unavailable` unless the trip pattern has one unambiguous GTFS
shape whose ordered stop matches are within 200 metres and whose consecutive
shape points are no more than 5 kilometres apart. A usable shape is returned
as `gtfs_shape`; clients must not turn stop coordinates into a transit
polyline when geometry is unavailable.
Each leg also includes `stops`, the ordered GTFS stops for that boarding
segment, in addition to the existing `boarding_stop` and `alighting_stop`
fields. Existing `route_id`, `route_name`, `route_long_name`, and `mode` fields
identify the source route; route names and historical stop order are not proof
of current service.
The Flutter client may request an OSRM driving geometry through each ordered
stop when a bus or jeepney has no usable GTFS shape. Such lines are explicitly
road-routed approximations, not verified operator paths. Walking access and
egress are routed separately with a pedestrian profile.

Road-leg fares use a separate distance calculation and never use the displayed
stop-to-stop straight-line estimate. For a bus or jeepney with an explicit
supported `fare_class`, the backend first measures the corresponding segment of
a GTFS shape only when every trip in the exact ordered stop pattern has the
same shape and the ordered stops have one unambiguous, direction-consistent
match. A fare quote identifies this distance as
`distance_source: "historical_gtfs_shape"`; this is historical feed geometry,
not verified current vehicle routing. If there is no usable shape, the backend
can request the OSRM driving route through every ordered transit stop. Such a
quote identifies `distance_source: "osrm_driving_approximation"` and is only a
road-distance approximation, not the actual bus or jeepney path. OSRM waypoint
snaps more than 200 metres from a GTFS stop are rejected. The 200-metre limit
reuses the existing GTFS shape/stop correspondence threshold.

For road legs, `fare_quote.distance_status` reports `available` or an
unavailability reason such as `missing_configuration`, `routing_failure`,
`invalid_response`, `invalid_distance`, or `waypoint_snap_too_far`.
`fare_quote.fare_status` identifies whether the fare is `available` or
unavailable because of distance, unsupported vehicle classification, an
unsupported fare rule, or unresolved fractional-kilometre charging.
`fare_quote.distance_note` explains the historical or approximate basis and
limitations. The existing scalar `fares_by_passenger` fields are unchanged:
road fares remain null when the route has no explicit supported `fare_class`,
the fare rule is unsupported, or its distance is not a whole kilometre.
Passenger fare maps remain objects, and a scalar route total is null if any
leg fare is unavailable.

Road legs and routes also include an additive `fare_range` object with
`currency`, `minimum`, `maximum`, `status`, `fare_basis`, `distance_source`,
`distance_status`, `availability_reasons`, and `note`. An eligible road leg
with a valid measured distance can have `status: "provisional"` even when its
scalar fare is unavailable. It spans the configured candidate schedules:
ordinary and air-conditioned PUB for `bus`, or traditional and modern/electric
PUJ for `jeepney`. It does not infer a class for the route. `fare_basis`
identifies each candidate's source document, configured effective date,
applicable-area metadata, preserved verification status, and its own regular
and discounted scenario outputs. The top-level `minimum` and `maximum` are
regular-passenger amounts; `fare_basis.discounted_ranges` separately exposes
the configured student, senior, and PWD calculations and does not change the
regular range.

Fractional-kilometre charging remains unresolved. For numeric ranges only, the
backend calculates each candidate with the existing fare calculator at the
adjacent whole-kilometre scenario inputs (`max(1, floor(distance_km))` and
`ceil(distance_km)`) and uses the lowest and highest scenario results as a
provisional bracket. This is an estimate method, not an official rounding or
charging rule, and is disclosed by `fractional_distance_method` and the
`road_fare_range_estimation` entry in `fare_config.json`. The bracket is not
guaranteed to contain the actual fare.

Broad bus eligibility is not established by the historical feed. A bus range
therefore exposes the assumption that ordinary/air-conditioned PUB schedules
apply; route metadata that explicitly identifies P2P, provincial, EDSA
Carousel, UV Express, airport, or premium bus service is excluded and remains
unavailable. The historical feed also does not establish current operation or
exact road paths. `historical_gtfs_shape` is historical geometry, while
`osrm_driving_approximation` is a road-distance approximation, not transit
geometry or fare distance.

Route-level ranges sum complete per-leg ranges only. A supported exact rail
fare can be combined with a road estimate; if any transit leg is unavailable,
the whole-route range is null rather than a partial total. Rail-only
route-level ranges retain `status: "not_applicable"`. These candidate schedules
retain their configured verification statuses; the repository does not include
the original LTFRB guide images and the supplied metadata does not establish
current applicability or all route eligibility. Ranges are estimates, not
guaranteed fare quotes. Test-only synthetic fixture values remain isolated in
backend tests and are not enabled by `/plan`, an environment variable, or
production configuration.

Errors use:

```json
{"error":{"code":"invalid_request","message":"..."}}
```

Relevant status codes are `400` for invalid JSON, `413` for an oversized body,
`422` for invalid fields, `404` for unknown paths, and `500` for server startup
or data failures. Request bodies are capped at 16 KiB.

## Configuration

- `PORT` defaults to `8000`.
- The server binds to `0.0.0.0`.
- `QUICKROUTE_ENV` is `development` or `production`.
- `QUICKROUTE_CORS_ORIGINS` is an optional comma-separated exact HTTPS origin
  list in production. For local Flutter Web testing, production also allows
  the exact `http://localhost:7357` origin when explicitly configured.
  Development allows localhost ports 7357 and 55500 by default. Wildcard
  origins are rejected.
- `QUICKROUTE_MAX_SNAP_DISTANCE_METERS` defaults to `1000`. An origin or
  destination farther than this distance from every stop in the loaded GTFS
  feed returns `422` with error code `outside_supported_area`.
- `QUICKROUTE_OSRM_DRIVING_URL` is an optional server-side HTTP(S) URL for an
  OSRM service. The backend appends `/route/v1/driving/{coordinates}` and uses
  the returned route distance only after validating every snapped waypoint.
  Configure this variable in Render's environment for the
  `quickroute-transit-api` service to enable OSRM fallback fares. Without it,
  road fares requiring OSRM remain unavailable; no public OSRM endpoint is
  hardcoded. OSRM requests time out after 5 seconds and successful distances
  are cached in memory per ordered stop coordinates and configured URL.

The transit feed is the circa 2013–2015 Sakay.ph / DOTC GTFS data. Responses
must be disclosed as estimates and are not real-time schedule information.
The same snap-distance value can be supplied to Flutter builds with
`--dart-define=QUICKROUTE_MAX_SNAP_DISTANCE_METERS=1000`; keep the client and
backend values aligned when changing it. Flutter configuration uses Dart
defines such as `QUICKROUTE_API_BASE_URL`, `OSRM_WALKING_URL`,
`OSRM_DRIVING_URL`, and `CARTO_RASTER_TILE_URL`; a local `.env` file is not
required or bundled. Release builds default to the deployed Render API at
`https://quickroute-transit-api.onrender.com`; `QUICKROUTE_API_BASE_URL` can
override it. Debug builds without that define use the local development API.
