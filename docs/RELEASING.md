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

Once Apple has released `x.y.z`, it takes no further build of that version, not
even for TestFlight. Raise `x.y.z` in `pubspec.yaml` and
`lib/src/app_version.dart` before the next upload (1.0.0 went public on 31 December
2026, so builds after it are 1.0.1).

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
[streborn#2798](https://github.com/JRpersonal/streborn/issues/2798)) the app
is also offered as an APK in the
[releases](https://github.com/JRpersonal/streborn-mobile/releases) of this
repository. `.github/workflows/apk.yml` builds nothing for it: Google Play
makes a universal APK from every uploaded bundle and signs it with the app's
signing key, and the workflow publishes exactly that file. It uses the
`PLAY_SERVICE_ACCOUNT_JSON` secret of the uploads. The facts below were
checked on 2026-12-26.

### Publishing

A build that is already on Google Play (nothing is built or uploaded):

```sh
gh workflow run apk.yml -R JRpersonal/streborn-mobile                       # the newest one
gh workflow run apk.yml -R JRpersonal/streborn-mobile -f version_code=123   # this one
```

"The newest one" is the highest build number in the closed test, the open test
or production. A build that is only in internal testing needs its number.

Every later release by itself, once the Play upload went through (platform
`android` or `both`, `play_status` `completed`, from `main`):

```sh
gh variable set PUBLISH_ANDROID_APK -R JRpersonal/streborn-mobile -b true
gh variable delete PUBLISH_ANDROID_APK -R JRpersonal/streborn-mobile        # off again
```

The result is the public release `android-v<version>-<build>` with
`ST-Reborn-Android.apk` and its `.sha256`. The file name never changes, so
`releases/latest/download/ST-Reborn-Android.apk` is a permanent link as long as
the repository has no other releases. Publishing the same build twice fails
because the release exists. After a run by hand the tag sits on the newest
commit of `main`, not on the one the build came from.

### The pinned certificates

The workflow downloads what Google Play signed, and `tool/play_apk.py` checks the
signing certificates before anything is published. `PLAY_CERTS_SHA256` in it
holds the three the app carries: the first key, the current key (Google changed
it on the first day) and the post-quantum key. Any other set stops the run. The
values come from Play Console > Protected with Play > App signing. Only change
them after a key change that shows up there.

### What users can expect

- **Same key as on Google Play**
  ([Google describes this way](https://support.google.com/googleplay/android-developer/answer/9842756)
  of distributing outside Play), so the APK installs over the Play version and
  the other way round. The upload key plays no part and stays replaceable.
- **No automatic updates** from the app.
  [Obtainium](https://github.com/ImranR98/Obtainium) supports GitHub releases.
  By its source code (not tried on a phone) it compares release tags, so it
  also sees a new build of the same `x.y.z`: the build number is in the tag
  for that reason. It skips pre-releases by default, so these are none.
- **No build attestation.** The file is made by Google, so an attestation
  would claim a build that did not happen here. The checksum and the
  certificate are in the release text instead.
- **No Google Play services needed.** The app needs Android's own mDNS service
  and the system web view. `in_app_review` brings one Google library (Play's
  review dialog); it is only asked when the app was installed from Google
  Play, so this APK never uses it. It has not been run on GrapheneOS yet.
- **Play's automatic protection must stay off** (Play Console > App integrity).
  Its installer check
  [sends people to Google Play](https://support.google.com/googleplay/android-developer/answer/10183279)
  when the app was not installed from there. The script looks for it and stops.

### Google's developer verification

- Since 30 September 2026 certified Android devices in Brazil, Indonesia,
  Singapore and Thailand check installs from seven named stores (Google Play,
  Galaxy Store and others). Direct downloads are not affected yet. In 2027 the
  check goes worldwide and covers all apps on certified devices
  ([guide](https://developer.android.com/developer-verification/guides),
  [FAQ](https://developer.android.com/developer-verification/guides/faq), the
  answer on sideloading dated 15 July 2026).
- What is registered is a package name with its signing keys. Apps that use
  Play App Signing are registered automatically (FAQ), and this APK carries
  that key, so nothing more should be needed. Play Console > Android developer
  verification shows the state.
- GrapheneOS: the check is for certified devices and comes through Google Play
  services (FAQ). GrapheneOS is not a certified system, so it should not be
  affected. That is a conclusion from Google's text; no official GrapheneOS
  statement was found.

### F-Droid

Not possible as it is: the
[inclusion policy](https://f-droid.org/docs/Inclusion_Policy/) allows no
proprietary libraries, and `in_app_review` brings Google's review library. A
flavour without that package would qualify (the licence is Apache-2.0). It also
means a build recipe that compiles this Flutter version and app from source, a
review by F-Droid and usually F-Droid's own signing key, so it is only worth it
if several people ask.

## The one question for a review

`lib/src/platform/app_review.dart` shows the store's own review dialog once,
on the fifth day somebody has a speaker's page open. About also has "Rate ST
Reborn", which leads to the store. Neither appears before the app is public:

- **iPhone:** nothing to do. A TestFlight copy recognises itself and keeps the
  one question for the App Store version.
- **Google Play:** set `publicInPlay` to `true` in that file in the build that
  goes to production. A tester's review would not be public.

Both stores forbid a question of our own in front of the dialog, and iOS may
decide not to show it. There is no answer either way.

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
