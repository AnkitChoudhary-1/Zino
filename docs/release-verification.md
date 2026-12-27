# Verifying releases

This page explains how to check that the API image and Android APK you run came
from this repository and were not modified in transit.

## Container image

CI publishes `ghcr.io/ankitchoudhary-1/social-app-api` on every push to `main`
with:

- an immutable tag `sha-<full git commit>`
- a registry digest `sha256:...`
- Buildx provenance (`mode=max`) and SBOM attestations
- a Sigstore cosign keyless signature tied to the GitHub Actions workflow identity

Always deploy and verify by **digest**, not `:latest`.

### Find the digest

Use the digest printed in the GitHub Actions job summary ("Published API image"),
or inspect the registry:

```sh
docker buildx imagetools inspect ghcr.io/ankitchoudhary-1/social-app-api:sha-<full commit>
```

### Verify the signature

```sh
cosign verify \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --certificate-identity "https://github.com/AnkitChoudhary-1/social-app/.github/workflows/build.yml@refs/heads/main" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
```

A successful verification prints the certificate identity and OIDC issuer. Any
different identity or issuer should be treated as untrusted. Inspect the attached
Buildx provenance and SBOM attestations for the same digest with:

```sh
docker buildx imagetools inspect \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --format '{{ json .Provenance }}'
docker buildx imagetools inspect \
  ghcr.io/ankitchoudhary-1/social-app-api@sha256:<digest> \
  --format '{{ json .SBOM }}'
```

### Deploy and check the running version

Deploy the pinned digest on the AWS EC2 host (for example via the deployment's
image reference) and redeploy. Confirm the live commit before and after cutover:

```sh
curl -fsS https://16.4.64.9.sslip.io/version
```

The response includes `{"name":"social-app-api","version":"sha-<commit>","commit":"<commit>"}`.
`GET /healthz` is only a liveness check; it does not prove which code or database
is running.

## Android APK

Release APKs are signed with the project's private release key. The signing
certificate (public) is:

- **Subject:** `CN=Social App, OU=Android, O=Social App, C=IN`
- **SHA-256:** `01:E1:B4:F1:28:35:54:EB:05:CB:AF:2C:98:BA:9C:56:1B:E4:94:D5:3D:2F:84:25:53:69:46:42:21:02:2C:E6`
- **SHA-1:** `47:C2:A6:7D:35:87:56:4E:1C:CD:0F:75:1E:D4:A1:2B:EC:45:4B:A4`

Releases up to and including `v1.0.0` were signed with a retired certificate
(SHA-256 `C4:2F:27:7D:CA:B7:00:19:58:7F:51:78:28:DA:C4:E8:1B:30:31:9D:6B:6F:10:BF:F4:22:D5:E5:5F:2D:92:88`).
The signing key was rotated for `v1.0.1`; Android treats the two keys as
different signers, so uninstall `v1.0.0` or earlier before installing `v1.0.1`
or later. If Firebase API-key restrictions are enabled, register the new SHA-1
above on the Android app in the Firebase console.

Only trust an APK if its signer certificate digest matches the value above and it was
downloaded from an official release channel (or built locally from this
repository with the matching key). Never install an APK sent by a random account.

### Verify an APK

```sh
# Check the signer certificate and signature schemes (v2 or newer must verify)
$ANDROID_HOME/build-tools/<version>/apksigner verify --verbose --print-certs app-release.apk

# Record the artifact checksum for the release notes
sha256sum app-release.apk
```

`apksigner` should report `Verifies` and print the certificate SHA-256 digest
`01e1b4f1283554eb05cbaf2c98ba9c561be494d53d2f84255369464221022ce6`.

### Building a signed release locally

1. Back up the release keystore and passwords in a secure password manager / offline
   backup. Losing them prevents publishing updates to the same application ID.
   The keystore, passwords, and `mobile/android/key.properties` are gitignored
   and must never be committed or shared.
2. Configure one of:
   - copy `mobile/android/key.properties.example` to
     `mobile/android/key.properties` and fill in `storeFile`, `storePassword`,
     `keyAlias`, `keyPassword`; or
   - set `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
     `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD`.
3. Build:

   ```sh
   cd mobile
   flutter build apk --release
   ```

   Without a configured release key, Gradle fails the release task instead of
   falling back to debug signing.
4. Verify the result with `apksigner` as above and publish the APK SHA-256 in
   release notes.

### Automated signed APK in CI

Pushes to `main` run the `android-release` job in
`.github/workflows/build.yml`. When these repository secrets are configured it
builds, signature-verifies, checksums, and uploads the signed APK as the
`android-release-apk` artifact (30-day retention) and prints the SHA-256 in the
job summary:

- `ANDROID_KEYSTORE_BASE64` — base64 of the `.p12` release keystore
- `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`
- `GOOGLE_SERVICES_JSON` — Firebase Android config for
  `com.ankitchoudhary.socialapp`

Without those secrets the job logs a notice and skips the build; local signed
builds remain the fallback. The CI debug APK build and unsigned release builds
never receive the production key.
