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
  "max_results": 5
}
```

Coordinates are finite and within latitude/longitude bounds. `max_results`
defaults to 5 and must be from 1 through 10.

## Plan response

The response contains `routes`, snapped `origin_stop` and `destination_stop`,
`data_source`, `feed_vintage`, and `estimate_disclaimer`. Each route contains
`id`, `title`, `transfers`, `estimated_minutes`, `walking_distance_meters`,
`total_fare`, `fares_by_passenger`, `legs`, and GTFS metadata.
`estimated_minutes` is `null` when no schedule estimate is available.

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
  list in production. Development allows localhost ports 7357 and 55500 by
  default. Wildcard origins are rejected.

The transit feed is the circa 2013–2015 Sakay.ph / DOTC GTFS data. Responses
must be disclosed as estimates and are not real-time schedule information.
