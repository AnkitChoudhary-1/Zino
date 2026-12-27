# Zino mobile client

Flutter Cupertino client for the social app. See the [root README](../README.md) for backend setup, API configuration, release signing, and deployment.

## Layout

- `lib/app/` — `CupertinoApp` shell and scroll behavior
- `lib/core/` — platform services: secure-storage bridge (`platform_io*.dart`) and push notifications (`push_service.dart`)
- `lib/data/` — network and storage layer
  - `api_transport.dart` — HTTP transport and error mapping
  - `auth_api.dart` — auth endpoints and token refresh
  - `social_api.dart` — facade over feature APIs and repositories
  - `apis/` — feed, messages, profile, stories, devices
  - `models/` — API models
  - `local/` — `RepoCache` (per-user JSON cache) and `SessionStore` (secure tokens)
  - `repositories/` — cached feed and profile reads
- `lib/features/` — screens and widgets by feature
  - `auth/` — login, signup, verification, password reset, onboarding
  - `feed/` — Following/Explore feeds, Discover, posts, comments, stories, bookmarks
  - `chat/` — inbox, conversation screen, chat controller
  - `profile/` — profiles, follow lists, people search, notification prefs, sessions
  - `notifications/` — activity feed
  - `shell/` — authenticated tab shell
  - `shared/` — theme, formatters, and reusable widgets

## Run and test

```sh
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://127.0.0.1:8080
```

Release builds default to the deployed HTTPS API and reject missing or non-HTTPS `API_BASE_URL` values. Override with `--dart-define=API_BASE_URL=https://your-api-host`.

```sh
flutter build apk --release
```

Release signing reads `android/key.properties` or the `ANDROID_KEYSTORE_*` environment variables; see the root README and [release verification](../docs/release-verification.md).
