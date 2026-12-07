# Mobile

The Flutter Android app is not implemented yet. Its future local database is drift (SQLite).
Current decisions are recorded in [the architecture notes](../docs/architecture-decisions.md).

## Catalog and workout contract

The REST backend implements the agreed workout model: a name, a specific hangboard version and
ordered `sets`. Each set has `repetitions`, `hang_duration_seconds`,
`rest_between_repetitions_seconds`, `rest_after_set_seconds` and its own `grips`. A grip has
`hand` (`LEFT` or `RIGHT`), `hold_id` and `fingers`, so every set may use different holds and
fingers on each hand. Shared workouts are readable by all
authenticated users and managed by administrators. Private workouts belong to an individual user;
an administrator role does not grant access to other users' private workouts. Executions and
recordings belong to the user who performed the workout, including for shared workout definitions.
Both kinds of definitions are stored in PostgreSQL, not R2, and reference the shared board image
without duplicating it per user.

A workout has one active version. Editing creates a new immutable version containing the entire
definition.
An execution references that exact version, so later edits do not change its history or recording.
Restoring an older version changes the active selection without deleting or rewriting any version.
The active version is not necessarily the highest-numbered version after a restore; subsequent
edits use a new number above the previous maximum. The endpoints below are implemented.

A hold has an ID, name, type, optional administrator-entered `depth_mm`, and
`position: {x, y, width, height}`. Positions are normalized to the whole source image, including
its margins, with the origin at the top left. The client must preserve the image aspect ratio
and account for any letterboxing when drawing the regions. A published version keeps its image
and hold definitions unchanged. `image_url` is a temporary signed R2 URL, not a local asset
path; the client must obtain a fresh URL after expiry.

## REST endpoints

All paths below start with `/api/v1`. Mobile routes require the API access token. Routes under
`/admin` require the separate Google panel token and a verified email on the backend
`ADMIN_EMAIL` allowlist; a database role alone grants no panel access.

| Method and path | Behavior |
| --- | --- |
| `GET /hangboards` | Latest publication of each board; `limit` (1–100, default 50) and `offset`. |
| `GET /hangboards/{id}?version=1` | Exact publication; omitting `version` selects the latest. |
| `GET /workouts` | Active shared and the caller's private definitions, newest first; `limit` and `offset`. |
| `POST /workouts` | Create a private workout owned by the caller. |
| `GET /workouts/{id}?version=1` | Exact version; omitting `version` selects the active one. |
| `POST /workouts/{id}/versions` | Append a private workout version and make it active. |
| `DELETE /workouts/{id}` | Delete the caller's private workout with every version and the caller's executions and recordings of it; `204`. Warn the user that this history disappears too. |
| `GET /workouts/{id}/versions` | All immutable versions of an accessible workout. |
| `PUT /workouts/{id}/active-version/{version}` | Select an existing version of the caller's private workout. |
| `GET /workouts/{id}/video?version=1` | Signed URL and expiry for a version's instructional video; omitting `version` selects the active one; `404` without a video. |
| `GET /executions` | Only the caller's history, newest performed time first; `limit` and `offset`. |
| `POST /executions` | Record an execution of an accessible exact workout version. |
| `GET /executions/{id}` | Owner-only history entry. |
| `POST /executions/{id}/recording` | Attach one optional MP4, multipart field `file`; rejects replacement with `409`. |
| `GET /executions/{id}/recording` | Owner-only signed read URL and expiry; `404` when absent. |
| `GET /admin/hangboards` | Same catalog reads, using panel authorization. |
| `GET /admin/hangboards/{id}?version=1` | Same version selection, using panel authorization. |
| `POST /admin/hangboards/{id}/versions` | Publish an image and the complete board definition atomically. |
| `DELETE /admin/hangboards/{id}` | Delete every version, its holds and images; `409` while any workout, including a private one, uses the board. |
| `/admin/workouts` and its version paths | Same reads, restore and video link as above, exclusively for shared definitions. |
| `POST /admin/workouts`, `POST /admin/workouts/{id}/versions` | Multipart: `definition` (JSON string), optional `video` (MP4), optional `remove_video`. |
| `DELETE /admin/workouts/{id}` | Delete a shared workout with every version and video; `409` once anyone recorded an execution. |

A workout create/edit body is the complete definition, not a patch:

```json
{
  "name": "Pocket workout",
  "hangboard_id": "beastmaker-1000",
  "hangboard_version": 1,
  "sets": [
    {
      "repetitions": 6,
      "hang_duration_seconds": 7,
      "rest_between_repetitions_seconds": 3,
      "rest_after_set_seconds": 180,
      "grips": [
        {"hand": "LEFT", "hold_id": "bm1000_upper_left", "fingers": ["MIDDLE", "RING"]},
        {"hand": "RIGHT", "hold_id": "bm1000_upper_right", "fingers": ["MIDDLE", "RING"]}
      ]
    },
    {
      "repetitions": 4,
      "hang_duration_seconds": 10,
      "rest_between_repetitions_seconds": 5,
      "rest_after_set_seconds": 0,
      "grips": [
        {"hand": "LEFT", "hold_id": "bm1000_upper_left", "fingers": ["INDEX", "MIDDLE", "RING"]}
      ]
    }
  ]
}
```

Responses keep these fields at the top level and add `id`, `version`, `active_version`,
`owner_id` (`null` for shared workouts), version `created_at`, and `has_video`. Only shared
workout versions can carry an administrator video; read it through the video endpoint. A set has one or two grips,
at most one per hand; both hands may use the same hold. Finger values are `THUMB`, `INDEX`,
`MIDDLE`, `RING`, and `LITTLE`, without duplicates; responses always list them from thumb to
little finger. Every selected hold must belong to the exact board publication. Durations are
seconds; both rests may be zero. Repetitions and hang duration are positive.

An execution body contains `workout_id`, `workout_version`, and `performed_at` (an ISO 8601
instant with a timezone, at most 5 minutes later than server time to tolerate a phone clock
that runs ahead). Its response adds `id`, `user_id`,
`created_at` and nullable `recording_id`. The client resolves its historical definition with
`GET /workouts/{workout_id}?version={workout_version}`. Creating an execution needs no R2 operation;
recording upload is a separate, optional request.

Board publication is multipart: `image` contains a JPEG/PNG and `definition` contains a JSON
string with `name` and `holds`. Every hold contains `id`, `name`, `type`, `position` and optional
`depth_mm`. Supported types are `EDGE`, `POCKET`, `JUG`, `SLOPER`, `PINCH`; draft `null` types must
be classified before publishing. The slug comes from the path; the server allocates the next
version. Each publication carries its image, even when only hold definitions change. Board reads
return top-level `id`, `name`, `version`, `holds`, `created_at`, `image_url` and
`image_url_expires_at`. Hold IDs are unique within each publication.

A recording read returns `url` and `expires_at`. Signed URLs are bearer credentials: do not log
or persist them, and fetch a new one after expiry. Foreign private resources return `404` without
issuing a URL. Unsupported signatures return `415`, oversized files or multipart requests `413`,
invalid definitions `422`, rejected/concurrent writes `409`, and unavailable storage `503`.
A `422` for a well-formed request has a fixed `detail`: `Hangboard version not found`,
`A hold does not belong to the selected hangboard version`, or `Execution time is in the future`.
Version writes are serialized per workout/board. Existing versions and attached recordings are
not overwritten; when two recording uploads race, one gets `201` and the other `409`.
A user may delete only their own private workout, which takes their own history of it along.
Administrator deletion never cascades into user data: a board or shared workout that is still
referenced returns `409` with `Resource is still in use`. A previously cached board or
shared workout that now returns `404` has been deleted.

Apply the new migration with `uv run alembic upgrade head` before calling these endpoints.
The sample catalog files remain drafts and are not published by migrations or application startup.

## Google sign-in contract

The client uses a Google Android OAuth registration for its package name and signing certificate.
Request an **ID token** with the server OAuth client ID as `serverClientId`. That ID must match
the backend's `GOOGLE_CLIENT_ID` and must not be the ID used by the web admin panel.

| Dart operation | API request | Client behavior |
| --- | --- | --- |
| `signInWithGoogle()` | `POST /api/v1/auth/google` with `{"id_token":"…"}` | Exchange the Google ID token for an API token pair. |
| `refresh()` | `POST /api/v1/auth/refresh` with `{"refresh_token":"…"}` | Serialize refresh calls and replace the stored refresh token with the new one. On `401`, clear the session and ask the user to sign in again. |
| `signOut()` | `POST /api/v1/auth/logout` with `{"refresh_token":"…"}` | The API returns `204`; clear both local tokens even if offline and sign out of the Google client. An issued access token still expires at its original deadline. |

Token responses contain `access_token`, `refresh_token`, `expires_in` (seconds), and
`token_type: "bearer"`. Keep access tokens in memory and refresh tokens in secure device storage.
Send `Authorization: Bearer <access_token>` on authenticated API requests. Do not send token values
to logs or analytics. If a refresh response is lost after the server consumed its token, sign in
again: the old refresh token cannot be retried successfully.
