# Releasing ST Reborn (mobile)

How the store builds get signed, and what the owner sets up once. The store
listing itself (texts, privacy answers, review notes) is in
[STORE.md](STORE.md); the listing texts are in `fastlane/metadata/`.

| | |
|---|---|
| Application id / bundle id | `de.streborn.app` (tests: `de.streborn.app.RunnerTests`) |
| Store name | ST Reborn |
| Version | `version:` in `pubspec.yaml`, `x.y.z+N` |

`x.y.z` is the version users see (Android `versionName`, iOS
`CFBundleShortVersionString`). `N` is the build number (Android
`versionCode`, iOS `CFBundleVersion`) and must go up with **every** upload to
either store, also for a build that only goes to testers.

Nothing in this repository holds a key. No key has been generated for it;
the owner creates them as described below and keeps them outside the repo.

## CI today

`.github/workflows/ci.yml` runs on every push and pull request:

- **android** (ubuntu-latest): `flutter analyze`, `flutter test`,
  `flutter build apk --release`, `flutter build appbundle --release`.
  Artifacts: `st-reborn-android-apk`, `st-reborn-android-aab`.
- **ios** (macos-latest): `flutter build ios --release --no-codesign`.
  Artifact: `st-reborn-ios-runner-app-unsigned` (a zipped `Runner.app`,
  which no device will install; it proves the project builds).

Without the upload-key secrets the Android release build is signed with the
runner's throwaway debug key: fine for trying the APK on a phone, not
accepted by Google Play. Pull requests never get the secrets.

## Android: the upload key

### How Play App Signing works

Google Play signs what users download with the **app signing key**, which
Google generates and keeps (Play App Signing; it is mandatory for apps
published as an Android App Bundle, which every new app is). The developer
signs each bundle they upload with a separate **upload key**. Play checks the
upload signature, strips it, and re-signs with the app signing key.

The point for us: the key that matters forever stays with Google, and the
upload key can be reset if it is lost or leaks. A reset goes through Play
Console (Test and release > App integrity > Play app signing, "Request upload
key reset") and takes a day or two; until it is done, no update can be
uploaded. So back the upload key up anyway.

On the first upload of an AAB Play Console offers to create the app signing
key: accept "Google-generated key" (the default). Do not upload an own app
signing key.

### Create the upload keystore (owner, once)

`keytool` ships with every JDK, including the one inside Android Studio
(`<Android Studio>\jbr\bin\keytool.exe` on Windows). Run it **outside** the
repository:

```sh
keytool -genkeypair -v \
  -keystore upload-keystore.jks -storetype JKS \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload
```

It asks for a keystore password, the name fields (your name is enough) and a
key password (press Enter to reuse the keystore password). 10000 days is about
27 years; Play requires the key to be valid past 22 October 2033.

Then:

1. Store `upload-keystore.jks` and both passwords in the password manager and
   keep one offline copy. Never commit them; `.gitignore` excludes
   `key.properties`, `*.jks`, `*.keystore` (and `*.p8` for the Apple key).
2. Export the certificate, which Play may ask for (for example in an upload
   key reset):

   ```sh
   keytool -export -rfc -keystore upload-keystore.jks -alias upload -file upload_certificate.pem
   ```

### Local release builds

Create `android/key.properties` (git-ignored):

```properties
storeFile=C:/Users/<you>/keys/upload-keystore.jks
storePassword=<keystore password>
keyAlias=upload
keyPassword=<key password>
```

A relative `storeFile` is resolved against `android/`. Then
`flutter build appbundle --release` produces
`build/app/outputs/bundle/release/app-release.aab`, signed with the upload
key. Without a complete `key.properties` (and without the variables below)
the build logs "No upload key configured" and uses the debug key.

### CI release builds

`android/app/build.gradle.kts` also reads the key from environment variables
when `key.properties` does not exist:

| Variable | Meaning |
|---|---|
| `STR_UPLOAD_STORE_FILE` | path to the `.jks` file |
| `STR_UPLOAD_STORE_PASSWORD` | keystore password |
| `STR_UPLOAD_KEY_ALIAS` | `upload` |
| `STR_UPLOAD_KEY_PASSWORD` | key password |

CI fills them from these repository secrets (Settings > Secrets and
variables > Actions), on pushes only:

| Secret | Content |
|---|---|
| `STR_UPLOAD_KEYSTORE_BASE64` | the keystore file, base64 encoded (CI decodes it to `$RUNNER_TEMP` and deletes it after the build) |
| `STR_UPLOAD_STORE_PASSWORD` | keystore password |
| `STR_UPLOAD_KEY_ALIAS` | `upload` |
| `STR_UPLOAD_KEY_PASSWORD` | key password |

Setting them from PowerShell with the GitHub CLI:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("upload-keystore.jks")) | gh secret set STR_UPLOAD_KEYSTORE_BASE64 -R JRpersonal/streborn-mobile
gh secret set STR_UPLOAD_STORE_PASSWORD -R JRpersonal/streborn-mobile
gh secret set STR_UPLOAD_KEY_ALIAS -R JRpersonal/streborn-mobile -b upload
gh secret set STR_UPLOAD_KEY_PASSWORD -R JRpersonal/streborn-mobile
```

(`gh secret set` without `-b` prompts for the value, so the password never
lands in the shell history.) Once they exist, the `st-reborn-android-aab`
artifact of a push build is upload-signed and can go to Play Console by hand.

### Later: uploading from CI

A release workflow can push the AAB to a Play track (internal testing first)
through the Google Play Developer API, for example with fastlane `supply`,
which also uploads `fastlane/metadata/android/`. It needs a Google Cloud
service account invited in Play Console (Users and permissions) with release
rights for this app; its JSON key would be one more secret
(`PLAY_SERVICE_ACCOUNT_JSON`). Note that the Play API cannot create the app:
the very first AAB has to be uploaded in Play Console by hand.

## iOS: App Store Connect

The CI build is unsigned. A release workflow on `macos-latest` that uploads
to TestFlight needs two things: an App Store Connect API key (to upload and,
optionally, to let Xcode manage signing) and the signing identity.

### App Store Connect API key (owner, once)

App Store Connect > Users and Access > Integrations > App Store Connect API >
Team Keys > "+". Name it e.g. "ST Reborn CI", role **App Manager**. Download
the `.p8` file right away (Apple offers it exactly once) and note the
**Key ID** and the **Issuer ID** shown above the key list.

Repository secrets a release workflow would read:

| Secret | Content |
|---|---|
| `APP_STORE_CONNECT_API_KEY_ID` | Key ID, e.g. `ABC123DEFG` |
| `APP_STORE_CONNECT_API_ISSUER_ID` | Issuer ID (a UUID) |
| `APP_STORE_CONNECT_API_KEY_P8_BASE64` | the `.p8` file, base64 encoded |
| `APPLE_TEAM_ID` | the 10-character team id (Membership details) |

With these, fastlane (`app_store_connect_api_key`, then `pilot` for
TestFlight and `deliver` for the texts in `fastlane/metadata/ios/`) or
`xcrun altool --upload-app --apiKey <Key ID> --apiIssuer <Issuer ID>` (the
`.p8` placed as `~/.appstoreconnect/private_keys/AuthKey_<Key ID>.p8`) can
upload the build.

### Signing identity

Two ways; pick one when the release workflow is written.

1. **Manual certificate and profile.** In the Apple Developer portal create
   an **Apple Distribution** certificate (not the Developer ID certificate
   the desktop app uses for notarization) and an **App Store** provisioning
   profile for `de.streborn.app`. Export the certificate with its private key
   as `.p12` from Keychain Access. Secrets: `IOS_DIST_CERT_P12_BASE64`,
   `IOS_DIST_CERT_PASSWORD`, `IOS_PROVISIONING_PROFILE_BASE64`. The workflow
   imports them into a temporary keychain and builds with
   `flutter build ipa --release --export-options-plist=...`.
2. **Xcode-managed (cloud) signing** with the API key:
   `xcodebuild -allowProvisioningUpdates -authenticationKeyPath ...
   -authenticationKeyID ... -authenticationKeyIssuerID ...`. No certificate
   secrets, but Apple requires an API key with the **Admin** role for cloud
   managed distribution certificates (to verify before relying on it).

The project currently has no `DEVELOPMENT_TEAM` set; either path sets it to
`APPLE_TEAM_ID` at build time, or the owner sets the team once in Xcode
(Runner target > Signing and Capabilities) and commits that change.

## Icons

`python tool/make_icons.py <main repo>/desktop-app/build/appicon.png`
regenerates every Android and iOS icon and `store/play-icon-512.png` /
`store/app-store-icon-1024.png` from the desktop app's icon. Needs Pillow.

## Store screenshots and feature graphic

`python tool/make_screenshots.py` and `python tool/make_feature_graphic.py`
regenerate them; what they need and what they write is in
[STORE.md](STORE.md#regenerating). Rerun them when a screen or the
speaker's phone page changes visibly.

## Checklist for a release

1. Raise `version:` in `pubspec.yaml` (always the `+N` part).
2. Push; wait for CI to go green.
3. Android: take the upload-signed AAB from CI (or build it locally with
   `key.properties`) and upload it in Play Console, internal testing first.
4. iOS: on a Mac (or a later release workflow), `flutter build ipa`, upload
   with Xcode Organizer or Transporter, test through TestFlight, then submit.
