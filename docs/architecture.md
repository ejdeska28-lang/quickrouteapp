# QuickRoute Phase 0: Architecture and Setup

## Current roadmap status

Updated: 2026-12-30

QuickRoute has moved beyond the initial architecture phase. The current
prototype includes the Flutter application shell, Manila map, place search,
location action, bundled GTFS route planning, fare estimates, saved-trip
state, OSRM walking/driving geometry, and a Python standard-library HTTP
backend for route planning.

### Completed

- Flutter client foundation, responsive navigation, and trip/account/settings
  screens.
- CARTO raster map surface with map controls and attribution.
- User-triggered foreground location, plus Nominatim place search with Manila
  filtering and in-memory result coalescing.
- Bundled GTFS parser and direct/one-transfer itinerary planner.
- Passenger fare estimates and explicit historical-data assumptions.
- OSRM route-geometry requests with fallback behavior.
- Saved places, recent places, saved routes, and trip history persisted locally
  in the Flutter app.
- Python `/health` and `/plan` backend with bounded input validation, CORS
  configuration, and Render deployment configuration.
- SQLAlchemy database models and database API module for Supabase/PostgreSQL,
  seeded from the existing GTFS data in SQLite tests.

### Ongoing or pending validation

- End-to-end validation on Android, iOS, web, and Windows.
- Live GPS, Nominatim, OSRM, CORS, and Render connectivity checks.
- Supabase project provisioning, live TLS connection verification, and
  migration strategy. The database module is not an active phase-4 HTTP server
  dependency and must not be assumed deployed.
- Production CORS origin, domain, TLS, monitoring, logging, and abuse controls.
- Refresh or replacement of the historical 2013–2015 GTFS and fare assumptions
  with verified current Manila transit data.
- Review of transfer walking, service calendars, and current LRT operations.

### Roadmap

| Phase | Objective | Owner | Completion criteria |
| --- | --- | --- | --- |
| Production baseline | Validate the existing client/backend against real devices and a deployed HTTPS endpoint | Deployment & QA | Android/iOS/web smoke tests pass; CORS and TLS are configured; known limitations are disclosed |
| Data currency | Replace or augment historical GTFS with verified, dated routes and schedules | Transit Data | Authoritative sources and licenses are documented; schedule/route diffs are reviewed; stale estimates remain clearly labeled |
| Database activation | Move verified persistent data to Supabase through versioned migrations | Backend / Data | Live connection passes health checks; schema and seed behavior are migration-tested; backups and rollback exist |
| Account and trip sync | Decide and implement authenticated saved-trip storage | Backend / Flutter | Privacy model approved; auth and ownership rules are enforced; local-only behavior remains available |
| Operations | Add monitoring, rate limits, caching, and routine data-update runs | Backend / Operations | Alerts and dashboards exist; abuse limits are tested; deployment and rollback procedures are documented |
| iOS/Windows launch | Complete platform-specific builds and store/runtime checks | Mobile / Desktop | Platform builds, permissions, signing, and smoke tests pass |

Dependencies:

- Backend route planning and Flutter route UX both consume GTFS-derived
  estimates and fare assumptions.
- Supabase, authentication, and server persistence depend on live database
  provisioning and versioned migrations; they must not block the existing
  local read-only API.
- Nominatim and OSRM availability depend on provider terms, attribution,
  timeouts, caching, and cross-origin behavior.
- Production readiness depends on current transit data and deployment validation,
  not just passing local unit/widget tests.

Verified baseline at 2026-12-30:

- `flutter analyze`: no issues.
- `flutter test`: 87 tests passed.
- `python -m pytest -q` from `backend`: 31 tests passed.

## Current project and environment

The existing workspace is a Flutter starter project at the repository root.
It has Android, iOS, and web platform folders, one `lib/main.dart` counter
screen, and one counter widget test. It is not a Git repository, so Git history
and worktree status are unavailable. The project was preserved in place; no
application code or dependencies were changed in Phase 0.

| Component | Inspection result |
| --- | --- |
| Flutter | 3.47.5 stable |
| Dart | 3.13.4 |
| Android SDK | Installed at `E:\Flutter\AndroidSDK`, platform 36; Android licenses accepted |
| Java | Java 24 is selected by Flutter |
| Git | 2.53.0 installed; this workspace has no `.git` directory |
| Python | 3.13.14 installed; no backend project or dependency configuration exists yet |
| Android device/emulator | None connected; no AVD images are available |
| Other Flutter targets | Windows desktop and Edge are detected |
| Optional host tooling | Chrome and Visual Studio are missing; not needed for Android builds |

Flutter and the project's `android/local.properties` point to
`E:\Flutter\AndroidSDK`, but the process-level `ANDROID_HOME` currently points
to `C:\Android`. Align the Windows `ANDROID_HOME` user environment variable to
the installed SDK before relying on tools that read it directly. The Flutter
CLI currently resolves the correct SDK. Keep `android/local.properties`
machine-local.

`flutter doctor -v` reports the Android toolchain as ready. It reports Chrome
and Visual Studio as unavailable; those toolchains are not required for the
Android target. Device-based Android testing remains blocked until an emulator
is configured or a device is connected.

## Proposed architecture

Use a small client/server design and keep the supported geography and
transport data explicit:

1. **Flutter mobile app** owns screens, user input, map presentation, GPS
   permissions/location, and calls to the backend.
2. **FastAPI backend** validates requests, enforces the supported-area policy,
   composes walking/jeepney/LRT legs, ranks alternatives, and calls external
   walking-routing services when configured.
3. **Supabase PostgreSQL** stores verified landmarks, routes, stops, boarding
   and drop-off points, LRT stations, and route metadata. Add PostGIS only if
   spatial queries justify it.
4. **Map and walking providers** supply map tiles and pedestrian route geometry.
   Select providers only after checking pedestrian-routing support, attribution,
   privacy, caching, and usage terms. Do not treat a car-routing profile as a
   verified walking service.

The backend is the source of truth for the supported coverage boundary. Keep
the boundary in one configuration/data location and have APIs validate
origin/destination consistently; do not scatter coordinate checks through
screens or services. The precise Manila coverage polygon, EAC coordinates,
transit routes, stops, and station connections must be verified with the
researchers or authoritative sources before use. They are intentionally not
invented in Phase 0. No live service or real-time vehicle data is assumed.

### Suggested structure as implementation grows

Keep the current Flutter package at the project root rather than wrapping it in
a duplicate `mobile/quickroute_flutter` project. Add only folders needed by an
approved phase:

```text
lib/
  core/       # app configuration and shared infrastructure
  models/     # typed domain/API models
  services/   # API, location, and mapping integrations
  screens/    # app screens
  widgets/    # reusable UI components
test/
docs/
backend/      # introduce when backend implementation is approved
  app/
    api/
    models/
    services/
    database/
    utils/
  tests/
  data/       # curated, provenance-documented research data only
```

Do not create empty folders or a backend skeleton before the corresponding
implementation phase.

## Dependency plan

No dependencies were added in Phase 0.

| When needed | Candidate | Purpose / selection note |
| --- | --- | --- |
| Phase 1 | `flutter_map` 8.3.2 | Flutter map widget, camera/layer support, and built-in tile caching |
| Phase 1 | `latlong2` 0.10.1 | Geographic coordinates used by the map package |
| Phase 1 | OpenStreetMap standard raster tiles | HTTPS tile endpoint; visible attribution, appropriate native User-Agent, and provider-compliant caching are configured |
| Phase 2 | `geolocator` 14.1.2 | Location service checks and permission-aware current location |
| Phase 4 | FastAPI, Pydantic, Uvicorn | Local read-only transit data and route-planning API |
| Phase 4 | `http` | Flutter HTTP client for the transit API |
| Phase 5 | SQLAlchemy and `psycopg` | PostgreSQL/Supabase schema, server-side persistence, and data retrieval |
| Later data phase | PostGIS, if justified | Add spatial database features only when required; keep all database credentials on the backend |

Verify platform support and provider terms before adding future dependencies.

## Phase 1 implementation

The app now opens to an interactive Flutter Map centered on Emilio Aguinaldo
College-Manila, with a labeled EAC marker, pan/zoom gestures, zoom controls,
per-tile loading indicators, tile error placeholders, and a visible retry
message when tile requests fail. Route planning and transit data have not been
added.

The initial map center is approximately `14.5824218, 120.9863482`, from the
OpenStreetMap listing for Emilio Aguinaldo College
([OSM relation 11228659](https://www.openstreetmap.org/relation/11228659)).
Treat this as a map marker location, not as the future route coverage boundary.

Tiles use `https://tile.openstreetmap.org/{z}/{x}/{y}.png`. Attribution is
always visible on the map. Native builds identify the tile requests using the
non-template application package `org.quickroute.eacmanila`; web browsers send
their normal User-Agent and Referer. `flutter_map` 8.3.2 enables its built-in
HTTP-header-aware cache on native platforms, and web relies on browser caching.
Use the public OSM tile service only for normal interactive prototype viewing;
do not bulk-download, prefetch, or offer offline tiles. Its availability is
best-effort and subject to the
[OSM tile usage policy](https://operations.osmfoundation.org/policies/tiles/).

## Phase 2 implementation

The map has a user-triggered, one-shot current-location action. It requests
foreground location permission when needed, shows the current position and
recenters the map after a successful fix, and provides actionable feedback for
disabled location services, denied permissions, and permanently denied
permissions. Android declares coarse and fine location permissions; iOS uses
the when-in-use purpose string. The app does not request background location
or continuously track the user.

## Phase 2 verification record

- `flutter analyze`: passed with no issues.
- `flutter test`: passed (five map and location widget tests).
- Android debug APK: Gradle `assembleDebug` passed with Kotlin incremental
  compilation disabled for that invocation due to an incremental-cache issue.
- Live GPS and native permission prompts remain unverified because no Android
  emulator or device is configured.

## Phase 3 implementation

The active Flutter planner bundles and parses the Manila GTFS stops, routes,
trips, stop times, frequency data, route-mode mapping, and fare configuration.
It builds direct and up-to-one-transfer itineraries from the ordered GTFS stop
sequences. Transit ride geometry follows those stops; OSRM is used only for
walking access/egress geometry.

The planner filters trips by the selected date's GTFS service calendar and
frequency window. It estimates in-vehicle time from stop-time intervals and
waiting time from half the active headway or the next scheduled departure,
advancing the estimate across transfers. Selecting both endpoints immediately
shows available routes using the current local time by default; changing either
endpoint resets a custom departure override to "Leave now". A walking-only
alternative remains available when no transit service is scheduled, and its
geometry and distance are refined with OSRM when selected. Riders can choose
an alternate date and time; the displayed departure is not a live timetable.
The source feed is Sakay.ph
/ DOTC data from approximately 2013–15; its calendar dates were extended during
feed preparation and do not mean those services are currently operating.
Routes, schedules, durations, headways, and fares are estimates and may be
outdated. Transfer walking and connection slack are not included. Up to 10
matches are shown, and route rankings compare those results only.

Fare estimates are loaded from `data/reference/fare_config.json`: road fares
use mode-specific base/per-kilometre and discount rules, and rail fares use
station matrices. The feed cannot identify modern versus traditional jeepney
or ordinary versus air-conditioned bus, so the estimate assumes traditional
jeepney and city ordinary bus. Fare source/effective-date and assumption notes
are surfaced with each leg. Review the [GTFS README](data/gtfs/README.md),
[fare configuration](data/reference/fare_config.json), and [DOTC
license](data/gtfs/LICENSE.md) before redistributing or changing how the data
is used.

The data manifest counts and internal GTFS references were checked before use:
the 599 route IDs have corresponding route modes; route, trip, and stop IDs are
unique; and route, service, trip, and stop references are consistent. This
validation does not establish that historical routes are current or
operational. Review the
[GTFS README](data/gtfs/README.md) and [DOTC license](data/gtfs/LICENSE.md)
before redistributing or changing how the data is used.

## Phase 3 verification record

- `flutter analyze`: passed with no issues.
- `flutter test`: passed (nine tests), covering the bundled 531-stop feed, a
  direct LRT-1 route, transfer search, disconnected stops, and the route-search
  UI.
- Android debug APK: Gradle `assembleDebug` passed with Kotlin incremental
  compilation disabled for that invocation.

## Phase 4 implementation

The local FastAPI service exposes `/health`, paginated `/api/v1/stops` search,
and `/api/v1/routes/plan`. Transit CSV data is loaded and validated once when
the service starts; the API is read-only and has no database or secrets. Route
requests accept stop IDs, validate that both are in the loaded City of Manila
feed, and return direct and up-to-one-transfer options in the Phase 3 ranking
order. It does not expose the historical stop times as live departures.

The Flutter app fetches the complete stop list in bounded pages and submits
route searches to the backend. Its default API URL targets localhost on desktop
and web and the Android emulator host bridge on Android; it can be overridden
with `QUICKROUTE_API_BASE_URL`. Debug Android builds allow cleartext HTTP for
local development only. Release Android builds retain platform cleartext
defaults. For a physical device, use the development computer's LAN address
only on a trusted network.

## Phase 4 verification record

- Backend: `pytest` passed (four API tests for bundled GTFS access, stop search,
  route ordering, unknown stop handling, and request bounds).
- Flutter: `flutter analyze` passed; `flutter test` passed (eight tests,
  including API pagination, response parsing, backend error handling, and
  planner UI).
- The backend reads the bundled GTFS directory directly; the client no longer
  bundles a second copy of the large route/trip/stop-time files.
- The service was exercised through in-process API tests. End-to-end testing
  from an Android device/emulator remains pending.

## Phase 4.5 security hardening

The FastAPI service now uses an exact CORS origin allowlist configured through
`QUICKROUTE_CORS_ORIGINS`, with separate development defaults and an empty
production default. Production requires explicitly configured HTTPS browser
origins and disables interactive API documentation. Credentials are disabled;
CORS is not authentication and does not secure native app requests.

The Flutter API client accepts HTTP only in debug builds, keeps its 15-second
request timeout, avoids displaying backend error details, and validates
geographic coordinate ranges. Backend request validation rejects unexpected
fields and bounds inputs. GPS remains user-triggered, foreground-only,
unpersisted, and is not sent to the backend. Flutter runtime configuration is
provided with `--dart-define`; `.env` is neither loaded nor packaged. Backend
environment values are set directly in the shell or hosting environment. See
[security.md](security.md) for setup, test coverage, and remaining risks.

No production host or domain is configured. The backend remains a local,
read-only prototype without authentication or rate limiting. Device-level GPS
and network validation remains pending; see the security document before any
public deployment.

## Phase 5 backend and database foundation

The existing FastAPI service was retained and extended with SQLAlchemy models
for locations, transport modes, jeepney routes/stops/segments, LRT lines and
stations, and station connections. A server-only `DATABASE_URL` connects to
Supabase PostgreSQL through psycopg; remote PostgreSQL URLs require TLS. On
startup, the schema is created and the existing 2013–15 GTFS feed is seeded
only when the locations table is empty.

The database API provides location listing/search, historical jeepney route
and LRT line retrieval, nearby LRT station lookup, and a database readiness
health check. The legacy Phase 4 endpoints remain available without a database;
the new data endpoints return `503` until `DATABASE_URL` is configured.
`lrt_station_connections` is intentionally left unseeded because the feed does
not supply verified transfer-connection data. See [api.md](api.md) for table
details, endpoint parameters, and Supabase setup.

Backend tests passed (15 tests) against an in-memory SQLite database. A
separate smoke check seeded the bundled GTFS data into SQLite and exercised
the new endpoints. A live Supabase connection is unverified because no project
connection URL is configured. This prototype creates schema with SQLAlchemy
metadata rather than versioned migrations; do not use that as a production
migration strategy.

## Place search and route geometry

The planner searches OpenStreetMap Nominatim with a Philippines filter and a
Metro Manila-biased viewbox, while displaying only results inside the app's
Manila map bounds. Requests use an app-specific User-Agent where the platform
allows it, are serialized at the public service's one-request-per-second limit,
cache recent results in memory, and show retryable errors. A browser search for
EAC Manila returned a live Nominatim result. Browser-side OSRM requests and
cross-origin behavior remain unverified.
Search results are attributed to OpenStreetMap Nominatim in the UI.

Selected route legs request GeoJSON geometry from OSRM-compatible walking and
driving services. Configure `OSRM_WALKING_URL` and `OSRM_DRIVING_URL` with
Flutter `--dart-define` values to use other compatible endpoints. The default
driving demo is not traffic-aware; failures retain the approximate preview
line and are shown in trip details.

The default raster map style is CARTO Voyager with visible OpenStreetMap and
CARTO attribution. `CARTO_RASTER_TILE_URL` can override the default through
`--dart-define`.

The Flutter planner uses the bundled Manila GTFS data while querying the
transit API; local routes remain available as a fallback. Route, time, fare,
and discount assumptions are labeled as estimates, and unknown fares or
durations are shown as unavailable. Saved and recent places are stored locally
as full place records so external search results survive app restarts.

## Local workflow

From the project root in PowerShell:

```powershell
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d <device-id> --dart-define=QUICKROUTE_API_BASE_URL=http://10.0.2.2:8000
```

For Android, configure an Android Virtual Device in Android Studio or connect an
Android device with USB debugging enabled. Confirm it appears in the output of `flutter devices` before running the app.
Start the local backend as described in [README.md](../README.md) before opening
the planner. The Android emulator host URL shown above differs from the loopback
address used by desktop and web.

## Phase 0 verification record

- `flutter doctor -v`: Android toolchain ready; Chrome and Visual Studio
  unavailable as noted above.
- `flutter devices`: Windows and Edge detected; no Android target detected.
- `flutter build apk --debug`: passed; generated the debug APK. Gradle emitted
  Java restricted-native-access and Android SDK XML version warnings.
- `flutter analyze`: passed with no issues.
- `flutter test`: passed (one existing starter counter test).
- Git is installed, but `git status` cannot run because the workspace is not a
  Git repository.

## Phase 1 verification record

- `flutter analyze`: passed with no issues.
- `flutter test`: passed (one focused EAC map widget test).
- `flutter build apk --debug`: passed.
- Web preview: map tiles, EAC marker, zoom controls, and visible attribution
  rendered in the browser.
- Android runtime testing was not possible because no Android emulator or
  device is configured.

Phase 5 database foundations are present but pending live Supabase connection
and migration verification. The production baseline remains blocked on
deployed endpoint validation, real-device checks, and operational controls.
