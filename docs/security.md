# QuickRoute Security Configuration

Phase 4.5 hardens the existing local FastAPI service and Flutter client. This
is a prototype configuration, not a production security certification.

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
The API permits only the methods and header it currently needs (`GET`,
`POST`, and `content-type`), and does not enable credentials. Production also
disables the interactive API documentation endpoints. CORS controls browser
access; it is not authentication and does not restrict native Flutter clients.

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

For temporary physical-device development, bind Uvicorn to `0.0.0.0` only on a
trusted network and configure the computer's LAN URL in the debug Flutter
build. Restore the loopback bind when that test is finished.

## Client, API, and location safeguards

- Flutter release/profile builds reject a non-HTTPS API base URL; HTTP is
  accepted only in debug builds for local development. Normal TLS certificate
  verification remains enabled.
- API requests retain a 15-second timeout. Network and HTTP failures are
  translated to user-facing messages rather than displaying server response
  details. Unexpected backend exceptions use FastAPI's generic 500 response.
- Backend request models reject extra fields and bound stop IDs, route result
  counts, search text, pagination limits, and offsets. The backend verifies
  stop IDs against the loaded feed, and request bodies are capped at 16 KiB.
  The Flutter client applies matching input bounds and validates finite
  geographic coordinates and latitude/longitude ranges before using API data.
- Location is requested only after the user taps the map control. Android
  requests foreground coarse/fine location only; iOS declares when-in-use
  access. QuickRoute does not persist location or send GPS coordinates to the
  transit API, and rejects invalid location-provider coordinates.
- No private credential, API key, or `.env` file was found in the inspected
  application/backend source and configuration paths. `.env` and `.env.*` are
  ignored while `.env.example` remains shareable. Flutter `--dart-define`
  values are public configuration and must never contain private credentials.

## Remaining limitations

- The service has no authentication, authorization, rate limiting, or
  production deployment controls. It is read-only and currently intended for
  local prototype use; do not make it publicly accessible without a separate
  deployment review and appropriate abuse protections.
- CORS does not protect the native app or authenticate callers.
- Production CORS origins, hosting, TLS termination, monitoring, and
  operational secret management remain to be configured once a deployment is
  approved.
- GPS permissions and device-to-backend connectivity have not been verified
  on a physical device or emulator in this environment.
- The workspace has no Git repository, so whether any environment file is
  Git-tracked cannot be verified.

## Phase 4.5 security tests

Backend tests cover approved/unapproved origins, preflight behavior, disabled
credentials, empty/unset production origins, HTTPS-only production origins,
wildcard rejection, bounded inputs and request bodies, and generic
unexpected-error responses.
Flutter tests cover input bounds, invalid coordinates, safe HTTP/network
messages, and planner behavior. Run them with:

```powershell
Push-Location backend
$env:PYTHONPATH = "."
.\.venv\Scripts\python.exe -m pytest tests
Pop-Location
flutter analyze
flutter test
```

Phase 4.5 validation completed: backend `pytest` passed (11 tests, with one
upstream Starlette/httpx deprecation warning), `flutter analyze` reported no
issues, and `flutter test` passed (12 tests). These are local automated checks;
no physical-device or production deployment test was performed.

Passing these checks does not constitute a penetration test or production
security certification. Authentication, public-service rate limiting,
deployment hardening, and live device testing remain future work. The Phase 5
database uses a server-only `DATABASE_URL`; remote PostgreSQL connections
require TLS. Supabase connectivity still requires a project URL configured
locally and has not been tested in this environment.
