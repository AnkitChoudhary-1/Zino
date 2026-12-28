# Privacy notice

Last updated: 2026-12-28

This notice describes the data practices of the hosted Social App instance and
the open-source code in this repository. Self-hosted deployments are separate
operators and need their own notice. This document describes current practices;
it is not legal advice.

## Short version

- **No advertising, analytics, or third-party tracking SDKs are included.**
- **Direct messages are not end-to-end encrypted.** The server stores message
  text and can read it, including for abuse handling and backups.
- Public posts, comments, profile details, and unrevoked share links are visible
  to other people. Private accounts limit viewing to approved followers, but the
  operator can still access stored data.
- Passwords are stored as Argon2id hashes. Session and email/reset tokens are
  stored only as hashes. The app keeps session tokens in the device's secure
  storage.
- You can edit your profile, delete own posts/comments, revoke share links, remove
  avatars, block accounts, sign out or revoke sessions in the app, export your
  data via `GET /v1/me/export`, and permanently delete your account via
  `DELETE /v1/me`. See "Retention and deletion" and "Your choices".

## Data we collect and why

| Data | Why we store it |
| --- | --- |
| Email address, password hash, email-verification state | Create and secure an account, sign in, and send verification/reset codes. |
| Username, display name, bio, avatar, privacy setting | Provide your profile and let you choose who can see your content. |
| Posts (caption, image, dimensions), likes, bookmarks, comments, follows, follow requests, blocks | Provide the social features and visibility rules you choose. |
| Direct messages, conversation participants, read state | Deliver 1:1 text chats and unread counts. Message bodies are stored on the server. |
| Push/in-app notifications, reports you submit | Show activity and review abuse reports. |
| Session metadata: user agent, timestamps, expiry, hashed IP address; session revocation state | Keep you signed in, show active sessions, detect refresh-token replay, and limit abuse. |
| Rate-limit buckets keyed by hashed identifiers | Protect sign-in, signup, password reset, messaging, and other endpoints from abuse. |
| Share records and hashed share-link tokens | Let you share a public post and revoke links. Shared pages include caption, author name, and the post image while the link is valid. |
| Server logs: method, route pattern, status, duration, request ID | Operate, secure, and debug the API. Request bodies, query strings, tokens, and raw share paths are not logged. |

We do not intentionally collect precise location, contacts, calendar, or device
identifiers beyond the session user agent and crash-free diagnostic logs from
your hosting provider if enabled. The app requests network access for the API;
photo selection happens only when you choose an image.

## Who can see data

- **Other signed-in users:** your profile and content according to its privacy
  setting, follows, and blocks. Comments and likes are shown with your profile.
- **Anyone with an unrevoked external share link:** a shared public post's
  caption, image, and author name. Links expire after 7 days, can be revoked by
  the post owner, and stop working when the account becomes private, inactive,
  or the post is deleted.
- **Service operators:** people with access to the AWS EC2 host,
  database, media bucket, logs, or backups can read stored content and metadata. Administrative
  access is limited to the maintainer through SSH/host access and the
  token-protected `/admin` operator dashboard; there is no public admin signup or
  user-facing back office.
- **Infrastructure providers:** see "Subprocessors" below.

We do not sell personal data. We disclose data only to run the service, comply
with valid legal process, investigate abuse, or protect people from harm. If we
receive a legal request, we may be required to disclose data and will aim to
publish aggregate transparency information when permitted.

## Subprocessors and regions

Current hosted configuration (verify before relying on it for compliance):

- **Amazon Web Services (AWS)** — EC2 `t4g.small` hosting, PostgreSQL 17 Docker
  database, and private S3 media storage in Mumbai (`ap-south-1`); Elastic IP
  `16.4.64.9`. Credentials are held in the host's encrypted environment
  configuration.
- **GitHub** — source code, Actions CI, and the GHCR container registry. Do not
  put personal data or secrets in issues, commits, or CI logs.
- **DNSExit** — outbound transactional email delivery. Email addresses and the
  verification/reset message are shared with it. The free relay currently allows
  25 emails per day.
- **Resend** — optional email provider if configured by the operator; not used
  when SMTP delivery is configured.

The earlier Altare-hosted deployment has been retired; notes referring to it in
`docs/two-compute-migration.md` are historical. Regions and providers may change;
the repository history and deployment notes record changes.

## Retention and deletion

- When offline sending is available, Android keeps queued text, captions and
  delivery details in platform secure storage. Pending attachments are in
  app-private files. The web queue lasts for the current tab. The app removes
  pending items after delivery, on removal or sign-out, and when it processes
  items older than 48 hours. Removing a queued item cannot recall a delivery
  already accepted by the server. To prevent duplicate sends, the API stores
  the sender ID, request ID, destination, resulting item ID and timestamp for
  seven days, with hourly cleanup. These receipts contain no message content.
- Deleting a post or comment removes the database row and tries to delete stored
  media immediately. Share links and notifications for that item cascade.
- Blocking another account deletes the shared direct-message conversation and
  its messages.
- Revoking a share link makes it stop working immediately. Expired links and
  tokens are no longer accepted.
- Signing out revokes the current session; revoking a session or signing out of
  all devices invalidates its access and refresh tokens.
- Email verification/reset challenges are single-use and expire after 24 hours /
  30 minutes. Expired sessions, access tokens, challenges, and stale rate-limit
  buckets are pruned automatically (sessions 7 days past expiry, access
  tokens/challenges 1 day past expiry, rate-limit buckets after 24 hours of
  inactivity); limited rows may still persist in backups until those rotate.
- Expired stories (24 hours) are soft-deleted by a 15-minute background sweep
  that also removes their stored media.
- **Self-service account deletion (`DELETE /v1/me`):** requires your current
  password (`{"password": "..."}`). In a single database transaction, it deletes
  your account (`users`, `profiles`), sessions, access tokens, email/reset
  challenges, device tokens, posts, carousel media records, comments, likes,
  bookmarks, follows, follow requests, blocks, notifications, stories, story
  views/reactions, direct-message conversations/messages/reactions, share
  records, share links, and reports filed by or targeting you or your content.
  After commit, it performs best-effort deletion of all associated stored media
  objects (avatar, post images/videos, carousel items, DM media, and story
  media).
- **Self-service data export (`GET /v1/me/export`):** returns a JSON snapshot
  of your profile, posts (caption, timestamps, media count), comments, direct
  messages (peer username, body, timestamps), story metadata, bookmarks, and
  follower/following usernames. It omits password hashes, tokens, raw media keys,
  and binary media bytes.
- Server logs, database backups, and media backups have no automated retention
  schedule yet and may temporarily retain deleted records until rotated or
  purged. Operators must not keep them longer than needed for operations and
  incident response. This is an open hardening item.

## Security

Passwords use Argon2id with a per-user salt and never leave the app in plain text
over a TLS connection. Session/reset tokens and share tokens are stored hashed.
The Flutter app stores session tokens in platform secure storage and disables
Android app-data backup. Images are validated and re-encoded without EXIF/GPS
metadata; post images stream through authenticated API checks.

No system is perfectly secure. In particular, a compromised server, database,
device, or operator account can expose content because messages are not
end-to-end encrypted. Never send information you cannot risk exposing. Report a
vulnerability privately using [`SECURITY.md`](SECURITY.md).

## Your choices and rights

In **Profile → Account and data**, choose **Export my data** to save or share
the JSON file. It includes private messages. Choose a trusted destination;
deleting your account does not remove copies you saved or shared. To delete
your account, enter your current password, choose **Delete my account**, and
confirm permanent deletion.

You can correct profile data, delete content, export your data (`GET /v1/me/export`),
and permanently delete your account (`DELETE /v1/me` with your current password).
Depending on where you live, you may also have rights to restrict or object to
processing. For requests that cannot be completed through the API, use the
private channel in [`SECURITY.md`](SECURITY.md) with the subject "Privacy
request"; do not include unnecessary sensitive data. We may need to verify
ownership of the account before acting.

The service is not directed to children under 13 (or a higher minimum age where
required). If you believe a child created an account, contact us privately so it
can be removed.

## Changes

Material changes will be recorded in the repository history and, when practical,
announced in the app or release notes. Continued use after a change means the
updated notice applies to data collected after it takes effect.
