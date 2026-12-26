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

### Uploading from CI (Play)

`.github/workflows/release.yml` (Actions > Release > Run workflow, platform
`android` or `both`) builds the upload-signed AAB with the build number of the
run, checks that the bundle really carries the ST Reborn upload key, and hands
it to fastlane `supply` (`fastlane android internal` in `fastlane/Fastfile`),
which puts it on the **internal testing** track. The job `testers` then hands
it to everybody in the closed test, and the iPhone build to the TestFlight
group "Public Beta", without a further step. Platform `testers` with a
`build_number` does only that, for a build that is already uploaded.

On the iPhone side the older builds then leave the group, so testers see only
the newest one. That waits until Apple has let the new build through; a run
that ends before says so, and platform `testers` with the same number later
catches up. In Play the new release replaces the old one by itself.

It needs one more secret, `PLAY_SERVICE_ACCOUNT_JSON`: the JSON key of a
Google Cloud service account that is invited in Play Console (Users and
permissions) with release rights for this app. The service account already
used for another app of the same developer account works; it only needs this
app added to its permissions.

- The Play API cannot create the app, and Google takes the very first AAB
  only through Play Console: upload one by hand first (the CI artifact
  `st-reborn-android-aab` of a push is upload-signed).
- While the app was never published, Play accepts only **draft** releases;
  then set the workflow's `play_status` input to `draft`, which also keeps
  the build from the testers. The default is `completed`.
- Platform `listing` uploads the texts, icon, feature graphic and screenshots
  from `fastlane/metadata/android/` (`fastlane android listing`).

## APK without Google Play

For phones without Google Play (GrapheneOS, asked for in
[streborn#2798](https://github.com/JRpersonal/streborn/issues/2798)) the
release workflow can also publish the APK as a GitHub release of this
repository. **It is off** until the owner switches it on. The facts below were
checked on 2026-12-26.

### Switching it on and off

```sh
gh variable set PUBLISH_ANDROID_APK -R JRpersonal/streborn-mobile -b true
gh variable delete PUBLISH_ANDROID_APK -R JRpersonal/streborn-mobile   # off again
```

(or Settings > Secrets and variables > Actions > Variables). From then on
every Release run from `main` with platform `android` or `both` and
`play_status` `completed` also builds the APK, checks that it carries the same
certificate as the app bundle, and, once the Play upload went through,
publishes the release `android-v<version>-<build>`:

- `ST-Reborn-Android.apk`, one file for all processor types (about 55 MB; the
  name never changes, so `releases/latest/download/ST-Reborn-Android.apk` is
  a permanent link),
- `ST-Reborn-Android.apk.sha256`,
- a Sigstore attestation
  (`gh attestation verify ST-Reborn-Android.apk --repo JRpersonal/streborn-mobile`).

It is a normal, public release: the same build the beta testers get, at the
same time. Without the variable a run does what it did before. If the Play
upload fails, no APK is published. If only the last job fails, the files are
in the run's artifact `st-reborn-android-apk-release`.

### Decide the key before the first release

Android updates an app only when the certificate stays the same, so the key of
the first public APK stays for good.

- **Upload key (what the workflow does).** Google Play signs with Google's
  key, this APK carries the upload key. Changing between the two needs an
  uninstall, and the app forgets its remembered speakers. The upload key also
  stops being replaceable: after a reset in Play Console, everybody with the
  APK has to uninstall and install again, and whoever steals the key can sign
  updates for these phones.
- **Google's key (alternative, not built).** Play makes a universal APK signed
  with the app signing key from every uploaded bundle. Google
  [names downloading it](https://support.google.com/googleplay/android-developer/answer/9842756)
  as a way to distribute the same app elsewhere, and fastlane has
  [`download_universal_apk_from_google_play`](https://docs.fastlane.tools/actions/download_universal_apk_from_google_play/)
  for it. Both versions could then replace each other, the upload key would
  stay replaceable, and the key is the one Play registers for developer
  verification (below). The price: the APK comes from Google, so the
  attestation would only say that this workflow published it, not that it was
  built from this source.

### Updates

The app has no updater, and this APK gets none from Play.
[Obtainium](https://github.com/ImranR98/Obtainium) supports GitHub releases;
the user adds the repository address. By its source code (read on 2026-12-26,
not tried on a phone) it compares release tags, so it also sees a new build
of the same `x.y.z`: the build number is in the tag for that reason. It skips
pre-releases by default, so these releases are not marked as such.

### Google's developer verification

- Since 30 September 2026 certified Android devices in Brazil, Indonesia,
  Singapore and Thailand check installs from seven named stores (Google Play,
  Galaxy Store and others). Direct downloads are not affected yet. In 2027
  the check goes worldwide and covers all apps on certified devices
  ([guide](https://developer.android.com/developer-verification/guides),
  [FAQ](https://developer.android.com/developer-verification/guides/faq),
  the answer on sideloading dated 15 July 2026).
- What is registered is a package name together with its signing keys. Play
  registers its apps by itself; the upload key would have to be added to
  `de.streborn.app` in Play Console (Android developer verification >
  Add key), which can ask for a signed proof APK. If another key has more than
  half of the installs, adding one
  [takes a request to Google](https://support.google.com/googleplay/android-developer/answer/16984799).
  Do this before the 2027 rollout.
- Without it, people on certified phones would need Google's "advanced flow"
  (developer mode, restart, one day of waiting) or `adb`.
- GrapheneOS: the check is for certified devices and comes through Google Play
  services (FAQ). GrapheneOS is not a certified system and runs without Play
  services, or with them as an ordinary sandboxed app, so it should not be
  affected. That is a conclusion from Google's text; no official GrapheneOS
  statement was found.

### Google Play services

The app does not use them. Neither `pubspec.yaml`, the plugins' Gradle files
nor the manifest names Play services, Firebase or Play Core, and the
`classes.dex` of a CI release APK contains no such class. It needs Android's
own mDNS service and the system web view (Vanadium on GrapheneOS). It has not
been run on GrapheneOS yet. If GrapheneOS asks, the app needs the Network
permission.

### F-Droid

Possible in principle: the licence is Apache-2.0 and there are no proprietary
libraries, which is what the
[inclusion policy](https://f-droid.org/docs/Inclusion_Policy/) asks for. It
means a build recipe that compiles this Flutter version and app from source, a
review by F-Droid and usually F-Droid's own signing key (a third one), so it
is only worth it if several people ask.

## iOS: App Store Connect

Platform `ios` (or `both`) of the same workflow builds the signed IPA on
`macos-latest` and uploads it to **TestFlight** (`fastlane ios beta`). It
signs manually with a distribution certificate and an App Store profile kept
in secrets; the one-time setup makes both through the App Store Connect API,
so no Mac is needed for it.

### App Store Connect API key (owner, once)

App Store Connect > Users and Access > Integrations > App Store Connect API >
Team Keys > "+". Name it e.g. "ST Reborn CI", role **Admin** (creating
certificates and profiles through the API needs it). Download the `.p8` file
right away (Apple offers it exactly once) and note the **Key ID** and the
**Issuer ID** shown above the key list. The team id is under Membership
details.

### Certificate and profile (once, then yearly)

```sh
pip install pyjwt cryptography
python tool/ios_signing_setup.py --key-id <Key ID> --issuer-id <Issuer ID> \
    --p8 AuthKey_<Key ID>.p8 --team-id <team id> --set-secrets
```

It registers `de.streborn.app` if needed, creates an **Apple Distribution**
certificate from a private key made on this machine (not the Developer ID
certificate the desktop app uses for notarization), creates an **App Store**
profile with it, writes everything to `%USERPROFILE%\.str-mobile\ios`, puts
the `.p12` password into the Windows Credential Manager
(`streborn-mobile-ios-p12`) and, with `--set-secrets`, sets these secrets:

| Secret | Content |
|---|---|
| `APP_STORE_CONNECT_API_KEY_ID` | Key ID, e.g. `ABC123DEFG` |
| `APP_STORE_CONNECT_API_ISSUER_ID` | Issuer ID (a UUID) |
| `APP_STORE_CONNECT_API_KEY_P8_BASE64` | the `.p8` file, base64 encoded |
| `APPLE_TEAM_ID` | the 10-character team id |
| `IOS_DIST_CERT_P12_BASE64` | certificate and private key as `.p12`, base64 |
| `IOS_DIST_CERT_PASSWORD` | the `.p12` password |
| `IOS_PROVISIONING_PROFILE_BASE64` | the App Store profile, base64 |

Apple allows only a few distribution certificates per team; the script stops
when two exist already and names them. Never revoke one that another app's
builds still use. `--self-test` checks the key, CSR and `.p12` code offline.
Back up `distribution.p12` and its password; the certificate runs for a year,
then run the script again.

In the workflow the certificate goes into a throwaway keychain (`setup_ci`),
the Runner target alone switches to manual signing for the release build (the
plugin frameworks stay unsigned), `flutter build ipa` exports with the
profile, and `upload_to_testflight` sends the IPA without waiting for Apple's
processing (10 to 30 minutes). Platform `listing` also uploads the texts and
screenshots
(`fastlane ios listing`, no binary, no review).

## Icons

`python tool/make_icons.py <main repo>/desktop-app/build/appicon.png`
regenerates every Android and iOS icon and `store/play-icon-512.png` /
`store/app-store-icon-1024.png` from the desktop app's icon. Needs Pillow.

## Store screenshots and feature graphic

`python tool/make_screenshots.py` and then the same with `--publish`
regenerate them; what they need and what they write is in
[STORE.md](STORE.md#regenerating). Rerun them when a screen or the
speaker's phone page changes visibly.

## Checklist for a release

1. Raise `version:` in `pubspec.yaml` (the `x.y.z` part users see). The build
   number comes from the release run (run number + 100, or the
   `build_number` input) and goes up by itself.
2. Push; wait for CI to go green.
3. Actions > Release > Run workflow: platform `both` (Play internal testing
   and TestFlight). The first Play upload of a new app goes by hand, see
   above.
4. The beta testers get the build by themselves. For the public stores,
   test it on a phone, then promote it to production in Play Console and
   submit it for review in App Store Connect.
