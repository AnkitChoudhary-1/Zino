# Social App

Flutter Cupertino client and Go/PostgreSQL backend for an Instagram-style social app.

> Built using GPT 6.3 Astra.

Open source under the [MIT License](LICENSE). Security reporting is described in
[SECURITY.md](SECURITY.md), data practices in [PRIVACY.md](PRIVACY.md), the
technical threat model in [docs/security.md](docs/security.md), and release
verification in [docs/release-verification.md](docs/release-verification.md).

## Current milestone

Authentication and the social core are implemented:

- Email/password signup with single-use email verification codes
- Login with short-lived access tokens (10 minutes) and rotating refresh tokens (30 days)
- Password reset codes (30 minutes), which revoke existing sessions and access tokens
- Active-session listing, individual session revocation, logout, and logout-all
- Refresh-token replay detection that revokes the whole session set
- Argon2id password hashing, hashed opaque tokens, database-backed per-IP/per-account/per-user rate limits, and SMTP/Resend delivery
- Production hardening: pinned CI actions with Go/PostgreSQL integration tests, Flutter tests, `govulncheck`, gitleaks, Dependabot, CodeQL (when public), cosign keyless image signatures with provenance/SBOM, `/version`, and a required release signing key for Android
- Automatic profiles (default username `user_<16 hex>`), editable username, display name, bio, and avatar
- Public and private profiles with follow requests: cancellation, inbox pagination, approval/decline, automatic approval when switching back to public, and existing followers retained when going private
- Idempotent follow/unfollow and follower/following/post counts; private profiles restrict posts, follower lists, likers, comments, direct post access, notifications, and image reads to approved followers
- Blocking (removing follows, follow requests, and notifications, and hiding profile/content/activity), reporting users/posts, and bookmarking posts
- User search by username or display name, ranked by exact username, username prefix, display-name prefix, then substring
- Multiple-image carousel posts (up to 10 photos/GIFs per post), animated GIF support (frame-validated, stored verbatim), JPEG/PNG validation (up to 5 MB each), and captions up to 2,200 characters; owners can edit captions
- Comment likes, clickable `@mentions` and `#hashtags`, and `@mention` autocomplete across comments, DMs, and post captions
- Real-time notifications (SSE live banners + Firebase Cloud Messaging off-app push) with **notification edit/delete sync** (data-only FCM updates active DM notifications silently on edit and cancels them on unsend)
- Active Status (live green dot + persisted `last_active_at`) with reciprocal **Show Active Status** privacy toggle in Profile settings
- Rich Instagram-style DMs: instant SSE message delivery, animated typing indicator, swipe-to-reply with haptic threshold, custom Zino hold menu (wink-bubble reactions, spotlight clone, quick grid), reply jump with highlight, `"New messages"` unread divider, photo, **video, and voice DMs** (up to 500 MiB for video), in-conversation search, and message forwarding with a coral brand-colored sheet
- Outbox for text and media DMs, posts and stories. Upload progress, retry and removal are available from the feed or Messages. See [Offline sending](#offline-sending) for rollout requirements.
- Post details, authenticated post image retrieval, and paginated liker lists
- Idempotent post likes, like/comment counts on every post, and comments and replies (1–1,000 characters) with keyset pagination and owner-only deletion
- Home opens on Following (your posts and accounts you follow). Switch to Explore for recent posts across Zino. Both feeds use newest-first cursor pagination and separate per-account caches.
- Onboarding and Discover suggest public profiles based on shared connections and recent public posts. You can also search for people by name.
- **Profile → Account and data** lets you export a JSON file or permanently delete your account after entering your password and confirming.
- In-app notifications for likes, comments, and new follows, with unread counts, mark-one/mark-all read, and cleanup when likes, follows, comments, or posts are removed
- One-to-one private text messaging: idempotent conversation creation by username, inbox ordered by latest message with unread counts, chronological history with older-message keyset pagination, read receipts, and block-aware thread deletion
- Private S3 media bucket: post, DM, story, and carousel media stream through the authenticated, visibility-checked API; avatars use 24-hour presigned URLs
- Flutter Cupertino flows for signup, verification, reset, login, Following/Explore feeds, Discover search, create post, post details/caption editing/likes/comments, Activity notifications with an unread badge, profiles/follow requests/private accounts, follow lists, profile editing with avatar, blocking/reporting, saved posts, active sessions, secure token storage, and a Messages inbox/chat (with unread badge on Feed and Message buttons on profiles)
- Automatic Flutter access-token renewal and startup session restoration
- Ephemeral stories (image or video, 24-hour expiry, viewer lists, emoji reactions) with a 15-minute server cleanup sweep and an hourly auth-table cleanup sweep (run once at startup, then hourly)
- Public post share links (`/p/{token}`) with Open Graph previews, 7-day expiry, hashed tokens, and owner revocation; DM post sharing inside a conversation
- Comment replies (`parent_id`), voice/audio DMs, in-conversation message search, and per-kind notification preferences (likes, comments, follows, DMs)
- Token-protected operator admin dashboard (`/admin`) and JSON API for overview metrics, user lookup, manual verification, and recent activity

Validation passes with `go test ./...`, `go vet ./...`, `flutter analyze`, and `flutter test`. PostgreSQL integration tests pass against a disposable PostgreSQL 17 instance with `TEST_DATABASE_URL` set.

### Offline sending

Deploy the API with migrations 024 and 025 first. The client enables the outbox when `GET /v1/me` returns `delivery_version: 1`. Older servers keep the original single-attempt POST behavior. New users still need a connection to sign in, restore a session or start a new conversation.

While signed in, you can queue up to 50 items. The Android app stores the queue across restarts; the web app keeps it in the current tab. Uploads continue when switching screens. Android can suspend delivery when the app is backgrounded. Reopening the app resumes pending items after authentication. Interrupted uploads restart from the beginning. Network errors and 5xx responses retry with exponential backoff from two seconds to five minutes. Rejected items require a manual retry or removal. Items in a conversation stay in order. Pending items expire after 48 hours and signing out clears the queue.

For each new item, generate a fresh UUID and use `PUT` with the original POST payload at `/v1/posts/requests/{uuid}`, `/v1/stories/requests/{uuid}`, `/v1/conversations/{id}/messages/requests/{uuid}` or `/v1/conversations/{id}/media/requests/{uuid}`. Reuse that UUID only to retry the same item. The first write returns `201` with the created object. Retries return `200` with `{"id":"…","replayed":true}`. The first committed payload wins. Reusing a UUID for another destination returns `409`. Receipts are scoped to the sender and pruned hourly after seven days.

### Social API

All `/v1` endpoints require `Authorization: Bearer <access_token>` unless noted; the public share pages under `/p/{token}` require no authentication:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/v1/me` | Current profile |
| `PATCH` | `/v1/me` | Update `username`, `display_name`, `bio`, or `is_private` |
| `GET` | `/v1/me/export` | Export the current user's data as JSON (no password hash, tokens, or media bytes; 3/hour limit) |
| `DELETE` | `/v1/me` | Permanently delete the current account, owned data, sessions, and stored media (`{"password": "..."}`; 5/15 min limit) |
| `GET` / `PATCH` | `/v1/me/notification-prefs` | Read or update notification toggles (`likes`, `comments`, `follows`, `dms`; omitted fields are unchanged) |
| `PUT` / `DELETE` | `/v1/me/avatar` | Upload (`multipart/form-data` field `image`) or remove the current user's avatar |
| `GET` | `/v1/profiles/{username}` | Profile, privacy, follow/request, block, and content-access state |
| `POST` / `DELETE` | `/v1/profiles/{username}/follow` | Follow, request access, unfollow, or cancel a pending request (`204`) |
| `POST` / `DELETE` | `/v1/profiles/{username}/block` | Block or unblock a user (`204`) |
| `GET` | `/v1/profiles/{username}/followers` | Followers list, paginated |
| `GET` | `/v1/profiles/{username}/following` | Following list, paginated |
| `GET` | `/v1/profiles/{username}/posts?limit=&cursor=` | A visible user's posts |
| `GET` | `/v1/follow-requests?limit=&cursor=` | Current user's incoming follow requests, newest first |
| `POST` / `DELETE` | `/v1/follow-requests/{user_id}` | Accept or decline a pending request (`204`) |
| `GET` | `/v1/explore?limit=&cursor=` | Recent visible posts from all accounts |
| `GET` | `/v1/bookmarks?limit=&cursor=` | Current user's visible saved posts |
| `GET` | `/v1/search/users?q=&limit=&cursor=` | Search users by username or display name (1–50 character query) |
| `GET` | `/v1/suggestions/users` | Up to 12 active, onboarded public accounts with verified email, excluding yourself, existing follows, pending requests and blocks in either direction. Ranked by shared connections, latest public post, then profile creation time. Limited to 60 requests per 15 minutes per user. |
| `GET` | `/v1/notifications?limit=&cursor=` | Activity notifications newest first with actor, visible post thumbnail, and comment preview |
| `GET` | `/v1/notifications/unread-count` | Unread notification count (`{"count": n}`) |
| `POST` | `/v1/notifications/read` | Mark one notification read (`{"id": "..."}`) or all read with an empty body (`204`) |
| `GET` | `/v1/events` | Server-Sent Events (SSE) stream for live DM, presence, reaction, read-receipt, notification, and typing updates |
| `POST` / `DELETE` | `/v1/devices` | Register or unregister an FCM device token for push notifications |
| `GET` | `/v1/conversations?limit=&cursor=` | Inbox ordered by latest message with peer profile, active status, last-message preview, and unread count |
| `GET` | `/v1/conversations/unread-count` | Unread direct-message count (`{"count": n}`) |
| `POST` | `/v1/conversations` | Get or create the direct conversation with a username (`{"username": "..."}`) |
| `GET` | `/v1/conversations/{id}` | Conversation metadata and peer profile |
| `GET` | `/v1/conversations/{id}/messages?limit=&cursor=` | Message history newest first with keyset pagination, replies, reactions, and media metadata |
| `GET` | `/v1/conversations/{id}/search?q=` | Search the caller's message history in a conversation (up to 30 results) |
| `POST` | `/v1/conversations/{id}/messages` | Send a message (`{"body": "...", "reply_to_id": "..."}`, 1–2,000 characters) |
| `POST` | `/v1/conversations/{id}/media` | Upload a photo, video, or voice message DM (`multipart/form-data`: field `media` or `image`, optional `kind=audio`, `caption`, `reply_to_id`; up to 500 MiB for video) |
| `GET` | `/v1/messages/{id}/media` | Authenticated, participant-checked photo, video, or audio DM bytes (`private, no-store`) |
| `PATCH` | `/v1/messages/{id}` | Sender-only edit for text messages within 15 minutes (`{"body": "..."}`; updates active FCM notification) |
| `DELETE` | `/v1/messages/{id}` | Sender-only unsend (clears body/media, removes S3 object, and cancels active FCM notification) |
| `POST` | `/v1/messages/{id}/forward` | Forward a text, image, video, audio, or shared-post message to another conversation |
| `PUT` / `DELETE` | `/v1/messages/{id}/reaction` | Set (`{"emoji": "..."}`) or remove the viewer's emoji reaction on a message |
| `POST` | `/v1/conversations/{id}/typing` | Broadcast an ephemeral typing indicator to the peer (`204`) |
| `POST` | `/v1/conversations/{id}/read` | Mark incoming messages in a conversation read (`204`) |
| `GET` | `/v1/feed?limit=&cursor=` | Self + followed accounts feed |
| `POST` | `/v1/posts` | Create a post from `multipart/form-data` with `images` (up to 10 photos/GIFs) or `image` and optional `caption` |
| `GET` | `/v1/posts/{id}` | Fetch one visible post |
| `PATCH` | `/v1/posts/{id}` | Owner-only caption update (`{"caption": "..."}`) |
| `POST` | `/v1/posts/{id}/share` | Share a visible post (`{"channel": "external"\|"message", "recipient_username": "..."}`; external mints a 7-day public link for public accounts) |
| `DELETE` | `/v1/posts/{id}/share-links` | Owner-only revocation of all share links for a post (`204`) |
| `GET` | `/p/{token}` | Public share preview page (HTML, or JSON when `Accept: application/json`); requires no auth |
| `GET` | `/p/{token}/image` | Public share image while the token is valid, unrevoked, and the author is public/active |
| `GET` | `/v1/posts/{id}/image` | Authenticated, visibility-checked primary post image/GIF bytes (`private, no-store`) |
| `GET` | `/v1/posts/{id}/media/{index}` | Authenticated, visibility-checked carousel media item bytes (`private, no-store`) |
| `DELETE` | `/v1/posts/{id}` | Delete an owned post and its media |
| `POST` / `DELETE` | `/v1/posts/{id}/like` | Like or unlike a post (idempotent, `204`) |
| `GET` | `/v1/posts/{id}/likes?limit=&cursor=` | Paginated list of users who liked a visible post |
| `POST` / `DELETE` | `/v1/posts/{id}/bookmark` | Save or unsave a visible post (idempotent, `204`) |
| `GET` | `/v1/posts/{id}/comments?limit=&cursor=` | List comments oldest first with keyset pagination |
| `POST` | `/v1/posts/{id}/comments` | Add a comment or reply (`{"body": "...", "parent_id": "..."}`; 1–1,000 characters) |
| `PUT` / `DELETE` | `/v1/comments/{id}/like` | Like or unlike a comment (`{"like_count": n}`) |
| `DELETE` | `/v1/comments/{id}` | Delete an owned comment or one on an owned post |
| `POST` | `/v1/reports` | Report a `user`, `post`, or `comment` with a reason |
| `POST` | `/v1/stories` | Create a story (`multipart/form-data`: field `media` or `image`, optional `caption`; 30/15 min limit) |
| `GET` | `/v1/stories/tray` | Active stories grouped by visible user |
| `GET` | `/v1/users/{id}/stories` | Active stories for one user that the viewer may see |
| `GET` | `/v1/stories/{id}/media` | Authenticated story media bytes (`Range` supported for video) |
| `POST` | `/v1/stories/{id}/view` | Mark a story viewed (`204`) |
| `POST` / `DELETE` | `/v1/stories/{id}/react` | Set (`{"emoji": "..."}`) or remove the caller's story reaction (`204`) |
| `GET` | `/v1/stories/{id}/viewers` | Owner-only list of story viewers |
| `DELETE` | `/v1/stories/{id}` | Delete an owned story (`204`) |

Admin JSON endpoints use the `X-Admin-Token` header (or a bearer token equal to `ADMIN_TOKEN`); `/admin` serves a static HTML shell that prompts for the token and calls those endpoints. When `ADMIN_TOKEN` is unset, admin JSON routes return `503 admin_not_configured`:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/admin` | Self-contained operator dashboard (enter the admin token in the page) |
| `GET` | `/v1/admin/overview` | Aggregate user, post, message, story, report, and signup metrics |
| `GET` | `/v1/admin/users?q=` | Search users for moderation (up to 200) |
| `POST` | `/v1/admin/users/{id}/verify` | Set or clear the verified badge (`{"verified": true\|false}`) |
| `GET` | `/v1/admin/activity` | Recent signups, posts, messages, and reports |

Page size defaults to 20 (maximum 50). Feed, Explore, bookmarks, profile-post, liker, follow-request, and follower-list cursors are opaque keyset tokens; post/follow lists run descending. Post responses include `like_count`, `comment_count`, `liked`, and `bookmarked`. Post profile models include `is_private`, `follow_requested`, and `can_view_content`; `is_blocked` indicates that the viewer blocked the profile. User search returns profiles ordered by rank then username; its cursor is opaque over `(rank, username)`. Search treats `%` and `_` as literal characters. Errors use `invalid_query` for an empty or overlong query and `invalid_cursor` for a malformed cursor. Notification cursors are opaque keyset tokens ordered by `(created_at, id)` descending.

Private accounts keep their existing followers. Following a private account creates a pending request instead of a follow; cancelling is done by unfollowing. Declining deletes the request; accepting creates the follow and its notification. Switching a private account back to public accepts all eligible pending requests. While a post or account is outside the viewer's visibility, all content routes, likes, comments, bookmarks, follow lists, notifications, and image bytes are filtered or return `404`. Blocks also remove follows, pending requests, and notifications in both directions. Notifications are never created for self-actions; unliking, unfollowing, deleting a comment, or deleting a post removes matching notifications. Notification routes share the `notify-user` rate limit (600 requests per 15 minutes per user).

Direct messages are one-to-one text conversations between active accounts. A pair shares one conversation; creating it is idempotent, and an empty conversation stays hidden from the inbox until the first message is sent. Each user can only see conversations they participate in, and messages are limited to 1–2,000 characters while inbox previews are truncated to 160 characters. Blocking either participant deletes the conversation and its messages, so unblocking starts a fresh empty thread; sends and blocks are serialized so messages cannot slip into a thread being blocked. The Flutter chat is driven by SSE events (`message.new`, `message.updated`, `message.reaction`, `message.read`, `typing`) with a 60-second reconciliation fallback poll and exponential backoff reconnect (`Last-Event-ID`). Conversation and read routes share the `message-user` rate limit (1,200 requests per 15 minutes per user), sending uses `message-send` (300), starting conversations uses `conversation-start` (120), and marking read uses `message-read` (600).

Post images are streamed by the API so access can be revoked when privacy or blocks change. The `image_url` value in post and notification payloads is the authenticated `/v1/posts/{id}/image` path, not a reusable storage URL. Because older clients fetched `image_url` directly without authentication, deploy the API update together with the updated APK; old clients will not render post images after the backend switches to authenticated streaming.

## Live API

- Base URL: `https://16.4.64.9.sslip.io`
- Health check (liveness): `GET https://16.4.64.9.sslip.io/healthz`
- Readiness check (DB ping + media status): `GET https://16.4.64.9.sslip.io/readyz`
- Build identifier: `GET https://16.4.64.9.sslip.io/version` (returns version and source commit)
- Hosting: AWS EC2 `t4g.small` (ARM64, Ubuntu 26.04 LTS, 20 GiB gp3) in Mumbai (`ap-south-1`), Elastic IP `16.4.64.9`
- Reverse proxy: Caddy 2 (automatic Let's Encrypt HTTPS)
- Database: PostgreSQL 17 (`postgres:17-alpine`) on an isolated Docker network with automatic startup migrations
- Media: private AWS S3 bucket `zino-media-ap-south-1-723718224352` (`ap-south-1`), scoped IAM user `zino-api-s3` with least-privilege bucket access; post, carousel, DM, and story media stream through the authenticated, visibility-checked API
- Email: DNSExit SMTP relay (`relay.dnsexit.com:587`, STARTTLS) from `Zino <noreply@isolate.work.gd>`

Verified against the deployed API and managed database:

- Signup, verification-code delivery through the DNSExit relay, verification, login, and active-session listing
- Access-token renewal with refresh-token rotation and old-access revocation
- Refresh-token replay rejection and full session-set revocation
- Password-reset delivery through the DNSExit relay, password change, old-password rejection, and old-session revocation
- Logout and logout-all revocation
- Automatic migrations at container startup and `GET /healthz`
- Social core end-to-end: automatic profile creation and validation, idempotent follow/unfollow, upload validation, image upload to private S3, authenticated visibility-checked media streaming, unsigned read rejection, keyset feed and profile pagination, ownership-protected post deletion with media cleanup, and refresh-token rotation on social routes

Email was switched from Resend's testing sender because Resend rejects free public domains such as `work.gd`. The DNSExit relay free plan currently allows 25 emails per day with unlimited sender addresses and domains; upgrade the relay plan before scaling to 1,000–2,000 users. Initial mail from a new domain may be filtered to spam until the domain builds reputation; marking legitimate mail as not spam and upgrading to a higher-volume relay plan helps. Resend support remains available if a verified custom domain is added later and `RESEND_API_KEY`/`RESEND_FROM` are configured (Resend takes precedence over SMTP when an API key is set).

## Layout

- `backend/` — Go API and PostgreSQL migrations
  - `cmd/api/` — entry point: loads config, opens the database, applies embedded migrations, starts the HTTP server plus the story and auth cleanup loops
  - `internal/config/` — environment parsing and defaults
  - `internal/httpapi/` — HTTP routes, middleware, handlers, and request/response mapping
  - `internal/realtime/` — in-process SSE hub with PostgreSQL `LISTEN`/`NOTIFY` fan-out
  - `internal/social/`, `internal/auth/`, `internal/media/`, `internal/push/`, `internal/db/` — domain services and integrations (posts, profiles, messaging, stories, shares, admin, auth, media, push)
  - `migrations/` — SQL migrations embedded into the binary (`001`–`025`)
  - `scripts/` — disposable-database benchmark helpers
- `mobile/` — Flutter Cupertino app
  - `lib/app/` — app shell and theme wiring
  - `lib/core/` — platform services (secure storage bridge, push notifications)
  - `lib/data/` — transport, auth, feature APIs, models, local cache/session storage, repositories
  - `lib/features/` — screens and widgets grouped by feature (`auth`, `feed`, `chat`, `profile`, `notifications`, `shell`, `shared`)
- `docs/` — security and API decisions
- `Dockerfile` — production API image (unprivileged user, migrations embedded, `/healthz` health check)

## Configuration

The API reads secrets from the environment; never commit them.

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | PostgreSQL connection string. Required for authentication. |
| `RESEND_API_KEY` | Optional Resend sending API key. When set, Resend is used instead of SMTP. |
| `RESEND_FROM` | Verified Resend sender, for example `Social App <noreply@your-domain>`. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` | TLS SMTP delivery when Resend is not configured (production uses DNSExit: `relay.dnsexit.com`, port `587`, sender `Social App <noreply@isolate.work.gd>`). |
| `S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | Private S3/compatible media storage (`AWS_ENDPOINT_URL_S3` and `AWS_REGION` are fallbacks for endpoint and region). The bucket is private; post, carousel, DM, and story media are streamed by the API after access checks, while avatars use 24-hour presigned URLs. Without these variables, uploads are disabled and social endpoints return `media_not_configured`. |
| `FCM_CREDENTIALS_FILE` | Optional path to a Firebase service-account JSON file enabling FCM HTTP v1 off-app push notifications. When unset, push is disabled and SSE in-app notifications still work. |
| `ADMIN_TOKEN` | Optional shared secret enabling `/admin` and `/v1/admin/*`, sent as `X-Admin-Token` or a bearer token. When unset, admin routes return `503 admin_not_configured`. Use at least 32 random bytes; never commit it. |
| `LISTEN_ADDR` | API listen address (default `:8080`). |
| `MIGRATIONS_DIR` | Optional migration directory override; when unset the API applies the migrations embedded in the binary. |
| `TRUST_PROXY` | Set to `1` only behind a reverse proxy that manages `X-Forwarded-For` (enabled in the production image). |
| `PUBLIC_BASE_URL` | Optional HTTPS origin used when generating external share links; derived from the forwarded host/proto when omitted. |

If `DATABASE_URL` or email delivery is not configured, authentication endpoints return `authentication_not_configured` instead of accepting credentials. If media storage is not configured, image uploads return `media_not_configured`.

When the database is configured, the API prunes expired sessions (older than 7 days past expiry), access tokens and challenges (older than 1 day past expiry), and rate-limit buckets (untouched for 24 hours) once at startup and then hourly, so the auth tables stay bounded. A 15-minute background sweep soft-deletes expired stories and their media.

## Flutter client

Release builds default to the deployed HTTPS API. Debug builds default to `http://127.0.0.1:8080`. Override either with `--dart-define`:

```sh
cd mobile
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080

# Release build using the deployed API (default)
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk

# Release build pointing at another API
flutter build apk --release --dart-define=API_BASE_URL=https://your-api-host
```

The client rejects missing or non-HTTPS API addresses in release mode. The Android project uses application ID `com.ankitchoudhary.socialapp`, label `Social App`, and `INTERNET` permission; app-data backup is disabled.

Release builds are signed with the project's production keystore and no longer fall back to Flutter's debug key. Configure it privately in `mobile/android/key.properties` (gitignored) or with `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`; a release build fails fast if the key is missing. Copy `mobile/android/key.properties.example` to start. Keep the keystore and passwords out of git, back them up securely, and verify the APK's certificate against the fingerprint in [docs/release-verification.md](docs/release-verification.md). Replace the default Flutter launcher icon if desired.

## Local development

```sh
# Backend
cd backend
go test ./...
DATABASE_URL='postgres:///social_app?sslmode=disable' go run ./cmd/api
```

## Backend deployment

Build locally with `docker build -t social-app-api .`. The container runs as an unprivileged user and applies the migrations embedded in the binary at startup (`MIGRATIONS_DIR` can override with a directory on disk). Configure `DATABASE_URL` plus either the `SMTP_*` variables or `RESEND_API_KEY`/`RESEND_FROM` through the deployment platform's encrypted secret store. Never commit `deploy.env`, SMTP passwords, or API keys. Release images embed the commit and version through build arguments; verify them at `GET /version`.

CI (`.github/workflows/build.yml`) tests Go against a disposable PostgreSQL service and runs Flutter analysis/tests plus gitleaks; on `main` it publishes `ghcr.io/ankitchoudhary-1/social-app-api:sha-<commit>`, provenance/SBOM attestations, and a cosign keyless signature. On `main`, the `android-release` job also builds, signature-verifies, checksums, and uploads a signed release APK when the `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`, and `GOOGLE_SERVICES_JSON` repository secrets are configured; otherwise it exits after a notice without failing. The debug APK build in CI uses a placeholder `google-services.json` when the real `GOOGLE_SERVICES_JSON` secret is absent, because the google-services Gradle plugin requires the file even to compile. Verify and pin the image digest as described in [docs/release-verification.md](docs/release-verification.md); avoid deploying the mutable `latest` tag. The workflow token is read-only except for the publish/sign job, and all third-party actions are pinned to commit SHAs. After the repository becomes public, CodeQL runs on pushes and pull requests and dependency review runs on pull requests.

PostgreSQL integration tests execute `TRUNCATE ... CASCADE` and therefore must only run against an isolated disposable database:

```sh
TEST_DATABASE_URL='postgres:///social_app_test?sslmode=disable' go test ./... -count=1
```

The HTTP handlers' auth rate-limit test (`backend/internal/httpapi/auth_limits_test.go`) also requires `TEST_DATABASE_URL` and uses the same disposable database.
