# Chwytak administrator panel

Streamlit 1.67.0, Python 3.14. The panel calls only `/api/v1/admin` over HTTP. It has no database
connection, Cloudflare credentials, mobile JWT secret, or access to users' private workouts and
recordings. Backend authorization is checked on every rerun and every API operation.

## Local boot

From the repository root, `make boot` builds and starts PostgreSQL, the API, and this panel. Open
<http://localhost:8501>. The API remains at <http://localhost:8000>. `make down` retains database data.
The panel's `/_stcore/health` probe checks its process; authorization and API availability are
checked separately when the user enters the panel.

For host-side development, leave the API running, stop the containerized panel with
`docker compose stop admin`, then run:

```bash
make admin-install
make admin-run
```

Always use `python -m panel.launch` (or these Make targets). The launcher loads `Settings`, writes
Streamlit's required auth configuration to a private temporary file, and removes it on exit.
There is no checked-in `secrets.toml`, and secrets never appear in command-line arguments.

## Google sign-in

Use the separate **Web application** OAuth client whose ID matches the API's
`GOOGLE_ADMIN_CLIENT_ID`. The Android/mobile client is a different registration.

1. In Google Auth Platform → Clients, select the panel's Web client.
2. Add **Authorized redirect URI** `http://localhost:8501/oauth2callback` exactly, including the
   port and path. Localhost is allowed to use HTTP. A JavaScript origin is not required by this
   server-side OIDC flow; `http://localhost:8501` is the origin if you also configure it.
3. If the Google consent screen is in testing mode, add your account as a test user.
4. Add the values below to the root `.env` (or `admin/.env` for host-only overrides), then rerun
   `make boot`. `ADMIN_PORT` changes only the host port; update `ADMIN_REDIRECT_URI` and Google's
   registered callback when changing that port.

| Variable | Purpose |
| --- | --- |
| `GOOGLE_ADMIN_CLIENT_ID` | Panel's Google Web OAuth client ID; must match the backend. |
| `GOOGLE_ADMIN_CLIENT_SECRET` | Secret from that same Web client. |
| `ADMIN_COOKIE_SECRET` | Independent random secret, at least 32 bytes; do not reuse `JWT_SECRET`. |
| `ADMIN_REDIRECT_URI` | Public callback; local default `http://localhost:8501/oauth2callback`. |
| `ADMIN_API_URL` | API base URL on the host; default `http://localhost:8000`. Compose uses `http://api:8000`. |
| `ADMIN_PORT` | Host-side panel port, default 8501. Railway's `PORT` takes precedence. |
| `ADMIN_BIND_ADDRESS` | Host default `127.0.0.1`; Docker sets `0.0.0.0`. |
| `IMAGE_UPLOAD_MAX_BYTES` | Same upload limit as the API; default 10 MiB. |
| `RECORDING_UPLOAD_MAX_BYTES` | Same MP4 limit as the API, used for instructional videos; default 100 MiB. |

Generate the cookie secret locally, for example with `python -c "import secrets;
print(secrets.token_urlsafe(32))"`. Keep its value out of chat and commits.

Streamlit manages OIDC state and nonce. Only the ID token is exposed to server-side panel code
and sent as `Authorization: Bearer …` to the API. There is no pasted-token or development-auth
bypass. An expired token requires signing in again. Google login alone does not grant admin access:
the backend checks `ADMIN_EMAIL` on every request. Set it in the root `.env` for Compose (or the
API service environment on Railway), for example `ADMIN_EMAIL="first@gmail.com,second@gmail.com"`.
It accepts at most two distinct addresses, ignores case and surrounding whitespace, and rejects
invalid values at startup. Empty or absent means nobody has panel access. Restart the API after
changing the list; existing panel sessions must then satisfy the new list too. A database `admin`
role does not bypass this check. Do not copy this setting into the panel service.

The token must contain `email_verified=true`, with a Gmail address or a Workspace `hd` claim.
Google must confirm current ownership of the email; third-party addresses without `hd` do not
qualify. The account is still identified by `sub`. A permitted first panel login registers the
identity automatically; no mobile login or manual SQL role assignment is needed. See
[the architecture decisions](../docs/architecture-decisions.md#tożsamość-i-uprawnienia).

Official references: [Streamlit login](https://docs.streamlit.io/develop/api-reference/user/st.login),
[server-side tokens](https://docs.streamlit.io/develop/api-reference/user/st.user),
[Google redirect rules](https://developers.google.com/identity/protocols/oauth2/web-server).

## Catalog workflow

Load an existing publication, start a blank board, or load a bundled Beastmaker draft. Original
images and draft geometry come from `backend/data/hangboards`; Docker copies only the two PNGs
and catalog JSON. The files are not automatically published.

Select a hold on the photo or in the list. Draw new rectangles, move existing rectangles, or drag
the bottom-right handle to resize. Geometry is normalized against the **whole image**, including
its margins; it is not based on display pixels. The numeric fields provide precise corrections.
Set the name, stable hold ID, type and optional depth in millimetres, then click **Zastosuj dane
chwytu**. An unset depth remains `null`. Unknown draft types must be classified before publication.
Replacing the photograph retains geometry for manual review.

Draft edits stay in the current Streamlit session. Download draft JSON to keep work across browser
refreshes or server restarts, then load it and its image again. Removing a draft hold has an undo
button; previously published versions are never edited. Publication uploads the original
image bytes together with the complete definition and creates the next version.

**Usuń tablicę** permanently deletes a board with every version, its holds and images, after an
explicit confirmation. The API refuses while any workout, including a user's private one, uses
the board.

## Public workouts

Create a workout or edit an existing version. Select an **exact board version**. Every series has
its own repetitions, hang time, rest between repetitions, rest after the series, hands, holds and
fingers. Clicking a hold on the photo assigns it to the selected hand of the previewed series.
The two rests may be zero; finger combinations follow the thumb-to-little-finger order.

A workout also has an optional description, a difficulty level ("Nie określono" leaves it unrated)
and a warm-up in seconds, where 0 means no warm-up. The mobile app may add an exercise name,
grip technique and added load to a series; the panel does not edit them but keeps them unchanged in
the next version.

Duplicate, remove, and reorder draft series. Save creates a new active version. The history view
shows every immutable version and restores an older active selection without rewriting definitions
or execution history.

An optional instructional MP4 belongs to a workout version and is uploaded together with it. Without
a new file, the next version keeps the active version's video; **Zapisz nową wersję bez wideo**
leaves it out. Videos of the active and older versions can be previewed. Restoring a version
restores its video too.

**Usuń trening** permanently deletes a shared workout with every version and video, after an
explicit confirmation. The API refuses once anyone has performed it. The panel does not expose
private workouts, histories, user recordings or user-role management.

## Code layout

```
panel/app.py          entry point: settings, Google sign-in, /admin/me check, section choice
panel/launch.py       starts Streamlit with a private, generated auth secrets file
panel/client.py       the only HTTP code: /api/v1/admin calls and signed-media downloads
panel/config.py       Settings from the environment
panel/state.py        session-state keys and state.finish() after a successful write
panel/drafts/         pure draft validation (boards.py, workouts.py), no I/O
panel/views/          boards.py and workouts.py, each exposing page(api, settings)
panel/components/     the hold-rectangle canvas (holds.py + holds.js)
tests/conftest.py     the AppTest fixture with HTTP replaced; data and helpers in tests/ui.py
```

## Tests

From the root, `make admin-lint` runs Ruff and strict mypy; `make admin-test` runs unit and Streamlit
AppTest checks with a 90% branch-coverage gate. `make check` covers both backend and panel. Unit tests
replace HTTP and do not open sockets. CI builds both runtime images and sends both coverage reports
to Sonar. Existing required job names stay unchanged; `admin-check` is an additional job.

The optional browser sandbox runs the **real API and a separate PostgreSQL database**, with local
OIDC and in-memory object-store adapters instead of Google/R2. It has no production auth bypass.
The helper lives in `backend/tests/support/admin_sandbox.py`, is bound to loopback, and is excluded
from runtime images. Run from the repository root (choose a fresh database name):

```bash
docker compose exec -T db createdb -U hangboard chwytak_sprint3_tests_manual
# Set DATABASE_URL in the backend process environment to this test database, then:
uv run --directory backend alembic upgrade head
uv run --directory backend python -m tests.support.admin_sandbox
```

Start a second panel process with `ADMIN_API_URL=http://127.0.0.1:8011`, `ADMIN_PORT=8502`,
`ADMIN_REDIRECT_URI=http://localhost:8502/oauth2callback`,
`ADMIN_OIDC_METADATA_URL=http://localhost:8011/.well-known/openid-configuration`,
`GOOGLE_ADMIN_CLIENT_ID=chwytak-browser-sandbox`, `GOOGLE_ADMIN_CLIENT_SECRET=local-browser-fixture`,
and a separate `ADMIN_COOKIE_SECRET` of at least 32 bytes. Open `http://localhost:8502` and test both
fixture accounts. The backend helper sets its own one-address `ADMIN_EMAIL` allowlist. These settings are for this local sandbox only. It refuses database names outside
its test-name convention. The in-memory objects disappear when the helper stops; use a fresh database
for each new sandbox run. Existing database volumes and R2 objects are never reset by this helper.

Browser checks cover login/logout, role rejection, drawing/moving/resizing holds, manual depth,
publication, per-series holds and rests, creating/editing workouts, and restoring an older version.
A real Google/R2 smoke test additionally requires the actual Web OAuth configuration and bucket.

## Railway, after local review

No Railway deployment is performed by this sprint's local commands. When the local result has been
reviewed, create a separate `admin` service, use the repository root as its build context and
`admin/Dockerfile` as its Dockerfile. Use `/_stcore/health` as healthcheck, no migration command, and
set the public HTTPS callback to `https://<panel-host>/oauth2callback` in both settings and Google.
The API remains responsible for migrations. Supply only panel variables to this service; do not
copy database credentials, R2 keys or `JWT_SECRET`. The current GitHub deploy workflow still deploys
the API only; panel deployment will be configured when Railway is enabled.
