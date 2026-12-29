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
`walking_distance_meters` is the straight-line distance from each endpoint to
its snapped stop, summed as an access/egress estimate; it is not pedestrian
route geometry.
Each leg also has `geometry` and `geometry_source`. `geometry` is `null` and
the source is `unavailable` unless the trip pattern has one unambiguous GTFS
shape whose ordered stop matches are within 200 metres and whose consecutive
shape points are no more than 5 kilometres apart. A usable shape is returned
as `gtfs_shape`; clients must not turn stop coordinates into a transit
polyline when geometry is unavailable.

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
