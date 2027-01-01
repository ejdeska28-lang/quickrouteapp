# QuickRoute Security Configuration

This document describes security-relevant behavior of the current Python
standard-library HTTP API and Flutter client. This is a prototype configuration,
not a production security certification.

## Backend environment and CORS

The backend reads these variables when the application starts:

| Variable | Development | Production |
| --- | --- | --- |
| `QUICKROUTE_ENV` | `development` (default) | Set to `production` |
| `QUICKROUTE_CORS_ORIGINS` | Optional comma-separated exact origins; development defaults include ports `7357` and `55500` | Set verified HTTPS origins; `http://localhost:7357` is also allowed for local web testing; unset means no browser origins are allowed |
| `QUICKROUTE_MAX_SNAP_DISTANCE_METERS` | `1000` | Optional positive integer; sets the maximum distance from a GTFS stop |

Origins must be bare origins (scheme, host, optional port), without a path,
query, fragment, wildcard, or trailing slash. Production origins must use
HTTPS, except for the exact `http://localhost:7357` origin for local testing.
Only enable that exception while testing from the local Flutter web app; it
does not authenticate API requests or make the unauthenticated API private.
The API advertises `GET`, `POST`, and `OPTIONS` and allows the `content-type`
header for approved origins; it does not enable credentials. CORS controls
browser access; it is not authentication and does not restrict native Flutter
clients.

The Flutter app does not load or bundle `.env`. Set backend variables directly
in the shell, then start the server from the `backend` directory:

```powershell
$env:QUICKROUTE_ENV = "development"
$env:QUICKROUTE_MAX_SNAP_DISTANCE_METERS = "1000"
python app\main.py
```

In a second terminal from the project root, run Flutter Web on port `7357` to
use the default development origins:

```powershell
flutter run -d edge --web-port=7357 --dart-define=QUICKROUTE_API_BASE_URL=http://127.0.0.1:8000
```

For other browser ports, set `QUICKROUTE_CORS_ORIGINS` to the exact origin(s)
actually used. Native Android and iOS builds do not need CORS configuration.
Do not expose the development server to an untrusted network.

For a deployment, configure `QUICKROUTE_ENV=production` and provide
`QUICKROUTE_CORS_ORIGINS` only after the real frontend origin is known and
verified. Terminate TLS at a trusted server or reverse proxy and use an HTTPS
`QUICKROUTE_API_BASE_URL` when building the release app. No production domain
or server credential is provided by this project.

To test the deployed API from Flutter Web on this machine, set the Render
environment variable `QUICKROUTE_CORS_ORIGINS` to exactly
`http://localhost:7357`, then redeploy. Run Edge on port `7357` with
`--dart-define=QUICKROUTE_API_BASE_URL=https://quickroute-transit-api.onrender.com`.
Do not use a changing localhost port; other HTTP origins remain rejected in
production.

The standard-library server binds to `0.0.0.0`. For temporary physical-device
development, use the computer's LAN address only on a trusted network and
configure that address in the debug Flutter build. Do not expose the
development server to an untrusted network.

## Client, API, and location safeguards

- Flutter release/profile builds reject a non-HTTPS API base URL; HTTP is
  accepted only in debug builds for local development. Normal TLS certificate
  verification remains enabled.
- API requests use a 60-second timeout by default. Network and HTTP failures
  are translated to user-facing messages rather than displaying server
  response details. The standard-library server does not define a stable JSON
  error contract for unexpected exceptions.
- `POST /plan` validates finite, in-range coordinates, limits `max_results` to
  1–10, and caps request bodies at 16 KiB. Unrecognized JSON fields are not
  explicitly rejected. The Flutter client validates coordinate ranges and
  parses nullable fare and duration fields.
- Location is requested only after the user taps the map control. Android
  requests foreground coarse/fine location only; iOS declares when-in-use
  access. QuickRoute does not persist location or send GPS coordinates to the
  transit API, and rejects invalid location-provider coordinates.
- Flutter `--dart-define` values are public configuration and must never
  contain private credentials.

## Remaining limitations

- The service has no authentication, authorization, rate limiting, or
  production abuse protections. The Render deployment configuration does not
  make the read-only API private; review abuse controls before relying on it
  for sustained public use.
- CORS does not protect the native app or authenticate callers.
- The production CORS origin must be set to the actual Flutter Web origin in
  Render. Verify the deployed service revision and TLS behavior before release.
- GPS permissions and device-to-backend connectivity have not been verified
  on a physical device or emulator in this environment.

## Validation

The backend tests cover CORS behavior, input bounds, request body limits,
route planning, and fare behavior. Flutter tests cover API parsing, error
mapping, timeouts, and planner integration. Run the relevant checks with:

```powershell
Push-Location backend
.\.venv\Scripts\python.exe -m pytest tests
Pop-Location
flutter test test/transit_api_client_test.dart test/trip_state_api_integration_test.dart
flutter analyze
```

On 2027-01-01, the backend suite passed (61 tests), the targeted Flutter API
and integration suites passed, and `flutter analyze` reported no issues. These
are local automated checks; no physical-device or production deployment test
was performed.

Passing these checks does not constitute a penetration test or production
security certification. Authentication, public-service rate limiting,
deployment hardening, and live device testing remain future work. The inactive
database module expects a server-only `DATABASE_URL`; remote PostgreSQL
connections require TLS. The database API module is not mounted by the running
standard-library server, and live Supabase connectivity has not been verified.
