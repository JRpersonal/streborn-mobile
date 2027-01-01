# Store checklist (Google Play and App Store)

Everything the two store consoles ask for, with answers ready to paste. Items
marked **to verify** depend on current store rules or on a decision only the
owner can make. Signing and uploads are in [RELEASING.md](RELEASING.md).

| | |
|---|---|
| App name | ST Reborn |
| Package name / bundle id | `de.streborn.app` |
| Listing texts | `store/texts/<language>.txt`, one source for both stores; `python tool/store_texts.py` writes them into `fastlane/metadata/` |
| Languages | the app's 21 (`store/languages.json`); the App Store has no Lithuanian and Latvian. Default: English (United States) |
| Icons | `store/play-icon-512.png` (Play), `store/app-store-icon-1024.png` (App Store; also inside the build) |
| Website / marketing URL | https://st-reborn.de (German: https://st-reborn.de/de/) |
| Support URL | https://st-reborn.de |
| Privacy policy | https://st-reborn.de/privacy/ (German: https://st-reborn.de/de/datenschutz/) |
| Price | Free, no in-app purchases |
| Ads | None |

**Privacy policy.** Section 7b of both privacy pages covers this app. Keep it
in step with the answers below: the station search is the one thing that
sends something the user typed to a third party.

## Google Play: Data safety

Play Console > App content > Data safety.

| Question | Answer |
|---|---|
| Does your app collect or share any of the required user data types? | **Yes** |
| Encrypted in transit? | **Yes** (https) |
| Account creation | Users cannot create an account; no login with outside accounts |
| Can users ask for deletion? | **No** (I never receive the data) |
| Data type | App activity > **In-app search history**, nothing else |
| Collected / shared | **Both**; not ephemeral (unknown on the directory's side); optional |
| Purpose | **App functionality**, for both |
| Privacy policy | https://st-reborn.de/privacy/ |

Why "Yes": Google counts everything a web view inside the app sends off the
device. The speaker's page runs the station search in the web view and asks
the public directory radio-browser.info directly from the phone, with the
words the user typed. Logos and covers may also load from the internet, but
carry no data beyond the request itself. Everything else stays between the
phone and the user's own speakers, and the remembered speakers stay in the
app's local storage. No SDKs for analytics, crash reports or ads are included
(see the dependency table in README.md). After a crash the app offers to put
its own report into a mail; the user reads it there and sends it, or not.

Related declarations in App content:

- **Ads**: "No, my app does not contain ads."
- **Advertising ID**: the app does not use the advertising ID.
- **Government app**: No. **Financial features**: None. **Health**: None.
- **News app**: No.

## Apple: App Privacy

App Store Connect > the app > App Privacy.

- Data collection: **Yes**, one type: **Search History**, purpose App
  Functionality, not linked to the user, not used for tracking (the station
  search, see "Data safety" above).
- Privacy Policy URL: https://st-reborn.de/privacy/ (German localisation:
  https://st-reborn.de/de/datenschutz/; also in
  `fastlane/metadata/ios/*/privacy_url.txt`).

**Privacy manifest.** `ios/Runner/PrivacyInfo.xcprivacy` is bundled with
the app (Runner target, Copy Bundle Resources): tracking false, no tracking
domains, one collected data type (search history), and `NSPrivacyAccessedAPICategoryUserDefaults`
with reason `CA92.1` (shared_preferences keeps the remembered speakers in
`UserDefaults`, read only by the app itself). The plugins ship their own
manifests. `test/platform_config_test.dart` checks that the file stays in
the build. If App Store Connect still mails an "ITMS-91053: Missing API
declaration" warning, add the API category it names to that file.

**Siri and Shortcuts.** The answers stay as they are. The App Intents talk to
the user's own speakers on the local network and send nothing to me; the
speaker and station names go to iOS on the device, as the choices for a
phrase. No Siri entitlement and no `NSSiriUsageDescription` is needed: those
belong to SiriKit, not to App Intents.

## Content rating

**Google Play (IARC questionnaire)**, App content > Content rating:

- Email address for the certificate: the project's public contact address
  (not a personal one).
- Category: **All other app types** (a utility; not a game, not social,
  not news).
- Violence, fear, sexuality, nudity, language, controlled substances, crude
  humour: **No** to all.
- Gambling or simulated gambling: **No**.
- Do users interact or exchange content with each other? **No.**
- Does the app share the user's current physical location? **No.**
- Does the app allow purchases of digital goods? **No.**
- Unrestricted internet access (a web browser or search engine)? **No.**
  The in-app web view loads only pages on the user's local network; every
  internet link opens in the system browser.
- Is the app a web browser or search engine? **No.**

Expected result: IARC 3+, PEGI 3, USK 0, ESRB Everyone.

**Apple (Age Rating)**, App Information > Age Rating: "None" for every
content descriptor; Unrestricted Web Access **No**; User-Generated Content
**No**; Messaging and Chat **No**; Advertising **No**; Gambling and contests
**No**; Made for Kids **No**. Expected: 4+. **To verify**: Apple reworked the
questionnaire in 2025 (new 13+, 16+, 18+ tiers and extra capability
questions); the answers stay "No"/"None", but the wording on screen may
differ.

A note for both, in case a reviewer asks: the speaker's page can search and
play internet radio stations. The audio plays on the speaker, not in the app,
and the station list comes from the speaker, not from the app.

## Target audience (Google Play)

App content > Target audience and content:

- Target age groups: **18 and over** only.
- Could the store listing unintentionally appeal to children? **No.**
- The app is not designed for children and does not take part in the
  Families programme.

## Category

- **Google Play**: Music & Audio (alternative: Tools). Tags: Music, Audio,
  Remote control (pick what Play offers).
- **App Store**: primary **Music**, secondary **Utilities**.

## App access and review notes

Play Console > App content > App access: **"All or some functionality is
restricted"**, then add the instructions below (no login or credentials).
App Store Connect > the version > App Review Information > Notes: the same
text. Sign-in required: **No**.

Draft (English, both stores):

> ST Reborn is a remote for speakers that run STR, a free open-source
> software that keeps Bose SoundTouch speakers working after their cloud
> service was shut down. The app needs such a speaker on the same local
> network as the phone. It has no account, no login and no server of its
> own.
>
> Without an STR speaker on the network, the app runs its discovery
> (mDNS/Bonjour, the speakers' peer lists and a scan of the local /24) and
> then shows its first-run guide: it explains that STR is put on the speakers
> with the free desktop app from st-reborn.de and links there. If ordinary
> SoundTouch speakers without STR are on the network, the guide names them.
> This is the expected behaviour in a review environment.
>
> Because a reviewer is unlikely to have such a speaker, I recorded a demo
> video on real hardware: [LINK]. It shows the app finding two speakers,
> opening one, starting a station, changing the volume, and the first-run
> guide on a network without STR.
>
> On iOS the app asks for local network access on first start; please allow
> it, otherwise iOS blocks all discovery.
>
> If you would like a live session, contact me through the details above.

**Still to do: the demo video has to be recorded** on a phone with at least
one STR speaker (ideally an iPhone for Apple and an Android phone for
Google), uploaded unlisted (for example YouTube or a file link), and the link
put in place of `[LINK]`. Apple also accepts the video as an attachment in
App Review Information.

## Screenshots and graphics

**Google Play** (Main store listing > Graphics):

| Asset | Requirement | File |
|---|---|---|
| App icon | 512 x 512 PNG, up to 1 MB | `store/play-icon-512.png` |
| Feature graphic | **1024 x 500**, JPEG or 24-bit PNG without alpha | `android/<lang>/images/featureGraphic.png` |
| Phone screenshots | 2 to 8; JPEG or 24-bit PNG; each side 320 to 3840 px, the long side at most twice the short one; 1080 x 1920 or larger recommended | `android/<lang>/images/phoneScreenshots/` (6 each, 1080 x 1920) |
| Tablet screenshots (7" and 10") | optional, but needed for tablet visibility; same rules | `sevenInchScreenshots/` (1200 x 1920), `tenInchScreenshots/` (1600 x 2560) |

**App Store** (per localisation, 1 to 10 per size):

| Display | Size (portrait) | File |
|---|---|---|
| iPhone 6.9" | 1320 x 2868 (or 1290 x 2796); required, Apple scales it down for smaller iPhones | `ios/<lang>/iphone-6.9-*.jpg` (6 each) |
| iPad 13" | 2064 x 2752 (or 2048 x 2732); required for an app built for iPad | `ios/<lang>/ipad-13-*.jpg` (6 each) |

The file column is relative to the branch `store-media`, which holds nothing
but the pictures, as one commit; some 550 pictures do not belong into the
history of `main`.

**iPhone and iPad** (owner's decision, December 2026): the Runner project
builds for both (`TARGETED_DEVICE_FAMILY = "1,2"`). Apple does not let a
published app drop the iPad again.

### What the screenshots show

Every set has the same six screens, in each store language (the app's own
localisation), all JPEG without alpha:

| File | Screen |
|---|---|
| `01-speakers.jpg` | the speaker list with four demo speakers |
| `02-playing.jpg` | a speaker's page playing a station, keys below |
| `03-keys.jpg` | the keys on the second row (a key pressed twice), recently played, sleep timer |
| `04-find-station.jpg` | the station search |
| `05-setup-guide.jpg` | the first-run guide: no STR speaker found, two stock speakers named |
| `06-about.jpg` | About, with the trademark and "unofficial" notice |

Demo data only: placeholder speaker names (Living Room, Kitchen, Bedroom,
Office; in the language of each set, from `store/languages.json`, on the
native screens and on the captured speaker page alike), addresses from 192.0.2.0/24, placeholder device ids, invented
station names (Rockline FM, Bluebird Radio, Kestrel Indie, ...;
`STATION_NAMES` in `tool/shoot_phone_page.mjs` replaces the real station
names of the main repository's demo data) with letter tiles instead of logos. No status bar is drawn.
The text is Roboto everywhere, also on the iOS sets (San Francisco cannot be
used off a Mac), and a Windows font for Arabic, Japanese and Chinese. The phone page's emoji buttons are drawn by the PC that
renders them (Windows emoji on the sets in the repository).

Platform `listing` of `release.yml` uploads texts and pictures to both stores.

### Regenerating

```sh
python tool/make_screenshots.py            # every picture, into build/store-media/
python tool/make_screenshots.py --publish  # onto the branch store-media
```

`make_screenshots.py` needs Pillow, Node, Flutter and a checkout of the main
STR repository next to this one (`--str-repo` for another place) with its
screenshot harness installed once (`npm install` in
`desktop-app/frontend/screenshots`). It only reads that checkout. Three
steps:

1. `node tool/shoot_phone_page.mjs` renders the speaker's phone page (the
   page the app shows in its web view) in headless Chromium with the main
   repository's phone-page mock (`desktop-app/frontend/testkit/`), at the
   exact size and pixel ratio of the web view on each device, into
   `build/store-shots/page/`. `--skip-page` reuses an earlier capture.
2. `flutter test screenshots/` pumps the real app (the native screens,
   theme, localisation and discovery code, fed by the fake network from
   `test/support/fakes.dart`) at each store size with real fonts loaded, a
   fake `WebViewPlatform` drawing the step 1 capture where the web view
   sits, and writes `build/store-shots/raw/`. The iOS sets render with the
   iOS platform behaviour (centred titles, iOS back arrows). This folder is
   not part of `flutter test`, which runs `test/` only.
3. Turns every picture into a JPEG, checks the size, draws the feature graphics
   and lays everything out in `build/store-media/`. Look at it, then publish.

The device sizes live in three places that must agree: `DEVICES` in
`tool/shoot_phone_page.mjs`, `devices` in
`screenshots/store_screenshots_test.dart`, `DEVICES` in
`tool/make_screenshots.py`. Look at the results before uploading: a change
in the phone page (in the main repository) changes three of the six screens.

## Export compliance

- iOS: `ITSAppUsesNonExemptEncryption` is `false` in `ios/Runner/Info.plist`.
  The app has no encryption of its own; it talks plain HTTP to the speakers,
  and the only HTTPS (st-reborn.de) runs in the system browser. App Store
  Connect therefore skips the encryption question on each upload. No
  export compliance documents are needed.
- Google Play: no separate export questionnaire; the app content
  declarations include the general export-law confirmation when the app is
  created.

## Google Play: closed test before production (to verify)

Google requires **personal** developer accounts created after
13 November 2023 to run a **closed test with at least 12 testers who stay
opted in for 14 days in a row** before the account can apply for production
access (the number was 20 until December 2024). Organisation accounts are
exempt. This is my knowledge as of mid-2026; **verify** in Play Console
(Dashboard shows "Apply for production" and the progress) whether it applies
to this account and whether the numbers are still current.

If it applies: start the closed test as soon as the first AAB is ready, with
testers from the STR community (an opt-in link via a GitHub discussion
works), and keep 12 or more of them opted in for the full 14 days.

Also **to verify**: Google's developer verification for apps installed
outside Play (announced for 2026 in some countries, later worldwide). It
matters only if APKs are also offered for direct download; Play distribution
is covered by the Play Console identity verification.

## Apple guideline 4.2 (minimum functionality)

The full argument is in [README.md, "App Store note (guideline
4.2)"](../README.md#app-store-note-guideline-42). What is native, in short:

- discovery of the user's own hardware on the device: Bonjour browsing
  (`NetServiceBrowser` through the `nsd` plugin) of the STR service types
  and the speakers' own `_soundtouch._tcp` / `_bose-soundtouch._tcp`, the agents' peer lists, and a
  bounded scan of the local /24 on two ports;
- verification of every candidate against the agent's API, so routers and
  other devices never appear;
- the native speaker list: merged and de-duplicated by device id,
  remembered speakers shown at once and re-checked, "last seen" times,
  manual add by address, pull to refresh;
- opening the speaker directly in a home that has only one;
- the first-run guide, which detects stock speakers that do not run STR
  yet and names them;
- lifecycle handling for the speakers' sake: discovery stops and the web view
  is blanked when the app is hidden, so speakers can reach deep standby;
- localisation in the twenty-one languages of the speaker's phone page
  (Arabic right to left), including the local network prompt;
- the network state: a hint with the settings path when local network
  access is refused (discovery restarts by itself once it is allowed), a
  neutral note on a network without a home address, a VPN hint, and
  Mac-correct wording when the iPad app runs on a Mac.

What the web view shows is not a website: it is the page served by the
speaker on the user's own network. A reviewer may still ask for more native
features (for example native playback or preset buttons through the
agent's API); that is the fallback plan if 4.2 is raised.

Related, **to keep in mind**: guideline 5.2 (intellectual property). The
listing names Bose SoundTouch once, as compatibility, with the trademark
and "unofficial" notice; the name, subtitle and keywords carry no
trademark.

## What the owner does in the consoles

### Google Play Console

1. Check the account type and age: does the closed-test rule above apply?
2. Create the upload keystore and back it up ([RELEASING.md](RELEASING.md)).
3. **Create app**: name "ST Reborn", default language English (United
   States), App, Free. Tick the declarations (Developer Program Policies,
   US export laws, Play App Signing terms).
4. **App content**: privacy policy URL, Ads (No), App access (the note
   above), Content rating (questionnaire above), Target audience (18+), News
   (No), Data safety (in-app search history, see above), Government (No), Financial
   features, Health (none), Advertising ID (not used).
5. **Store settings**: category Music & Audio, contact email (the project's
   public address), website https://st-reborn.de.
6. **Main store listing**: paste from `fastlane/metadata/android/en-US/`,
   add the German (Germany) translation from `de-DE/`, upload the icon, the
   feature graphic and the screenshots.
7. **Testing**: Internal testing > create a release, upload the first AAB
   by hand, accept the Google-generated app signing key. Add testers (email
   list or Google group). Then Closed testing with 12+ testers for 14 days
   if required.
8. Countries and regions, then apply for production access and roll out.

Can be filled straight from this doc and the repo: steps 4 to 6 entirely,
the release notes, and the review note (once the video link exists).

### App Store Connect

1. **Agreements**: accept the current Apple Developer Program License
   Agreement when prompted (Business > Agreements). A free app needs no Paid
   Apps agreement, banking or tax forms.
2. **EU Digital Services Act**: declare the trader status (Business). As a
   trader, the address, phone and email entered there are shown on the EU
   storefronts. **Decision for the owner.**
3. **Register the bundle id**: developer.apple.com > Certificates,
   Identifiers and Profiles > Identifiers > "+", App ID, explicit
   `de.streborn.app`, description "ST Reborn". No extra capabilities are
   needed (Bonjour browsing needs only the Info.plist keys already set, not
   the multicast entitlement).
4. **Signing**: Apple Distribution certificate and App Store profile, or
   Xcode-managed signing ([RELEASING.md](RELEASING.md)); App Store Connect
   API key for a later CI upload.
5. **Create the app**: My Apps > "+", New App, iOS, name "ST Reborn",
   primary language English (U.S.), bundle id `de.streborn.app`, SKU e.g.
   `st-reborn-ios`, full access.
6. **App Information**: subtitle, categories (Music, Utilities), age rating,
   content rights (**to decide**: the app itself ships no third-party
   content; the speaker's page shows radio station names and logos from a
   public directory), add the German localisation.
7. **App Privacy**: Search History (see above), privacy policy URL.
8. **Pricing and availability**: Free, all countries (or a choice).
9. **Build**: upload from a Mac (Xcode Organizer or Transporter); the
   encryption question is answered by the Info.plist. Test through
   TestFlight: internal testers (team members) right away, external testers
   after a short Beta App Review.
10. **Version page**: texts from `fastlane/metadata/ios/`, screenshots,
    support and marketing URLs, App Review Information (contact name, phone
    and email, which reviewers see but users do not; the note above; the
    demo video), then Submit for Review.

Can be filled straight from this doc and the repo: steps 6 to 8 and 10
(except screenshots and the video), the review note, the URLs, and every
listing text.
