# Backend API and Supabase Setup

QuickRoute uses SQLAlchemy with a PostgreSQL connection to Supabase. The
backend reads `DATABASE_URL` at startup; keep the URL and its password in the
ignored root `.env` file or the deployment's secret store. The Flutter app does
not receive database credentials or Supabase service-role keys.

## Configure Supabase

1. Create a Supabase project and open its **Database** connection settings.
2. Copy the PostgreSQL URI for a direct or session-pooled connection. URL-encode
   special characters in the password.
3. Add it as `DATABASE_URL` in the root `.env`, for example using the
   placeholder shape in `.env.example`. Do not paste the real value into source
   files or commit it.
4. Start Uvicorn using the README command with `--env-file ..\.env`.
5. Confirm `GET /api/health` returns `{"status":"ok","database":"connected"}`.

Remote PostgreSQL URLs are normalized to the `psycopg` driver and require TLS;
the backend adds `sslmode=require` if it is absent and rejects
`sslmode=disable`. A configured database connection is checked during app
startup. The initial schema is created with SQLAlchemy metadata and seeded
once, when the `locations` table is empty. Later starts do not overwrite
existing database contents. Schema changes are not yet managed by Alembic
migrations.

Without `DATABASE_URL`, the Phase 4 read-only endpoints continue to work.
`GET /api/health` and the database-backed endpoints return `503` to report that
the database is not configured. Local tests use an in-memory SQLite database;
this verifies schema and query behavior, not a live Supabase connection.

## Initial schema and seed data

The initial schema contains:

- `locations`: GTFS stop identifiers, names, validated coordinates, source,
  and data vintage.
- `transport_modes`: LRT-1, LRT-2, bus, and jeepney mode identifiers.
- `jeepney_routes`, `jeepney_stops`, and `jeepney_route_segments`: routes and
  ordered stop patterns classified as jeepney in the bundled feed.
- `lrt_lines` and `lrt_stations`: LRT line and station associations.
- `lrt_station_connections`: schema only; no connections are seeded because
  the current feed does not establish verified inter-station transfers.

The only seed source is the bundled Sakay.ph / DOTC GTFS feed, circa 2013–15.
Responses include the source and vintage; they must not be interpreted as
current service information. Seeding occurs only when `locations` is empty to
avoid overwriting manually maintained records.

## Endpoints

| Method and path | Purpose |
| --- | --- |
| `GET /health` | Process health; remains available without a database |
| `GET /api/health` | Database readiness; returns `503` when unconfigured or unavailable |
| `GET /api/locations?limit=50&offset=0` | List locations, with bounded pagination |
| `GET /api/locations/search?q=...&limit=20&offset=0` | Search location names |
| `GET /api/routes/jeepneys?limit=50&offset=0` | List historical jeepney routes |
| `GET /api/routes/lrt` | List LRT lines |
| `GET /api/stations/nearby?latitude=...&longitude=...&radius_meters=5000&limit=10` | Find nearby historical LRT stations |
| `GET /api/v1/stops` | Existing Phase 4 GTFS stop search |
| `POST /api/v1/routes/plan` | Existing Phase 4 direct/one-transfer planner |

Location and route list limits are capped at 100; nearby search validates
latitude/longitude and caps radius at 50 km. These endpoints are read-only.
The nearby calculation uses geographic distance and does not provide walking
directions.

Interactive OpenAPI documentation is available at `/docs` in development.
Production mode disables it. Authentication and public-service rate limiting
are not included; do not expose this prototype publicly.
