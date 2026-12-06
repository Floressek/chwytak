# Mobile

The Flutter Android app is not implemented yet. Its future local database is drift (SQLite).
Current decisions are recorded in [the architecture notes](../docs/architecture-decisions.md).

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
