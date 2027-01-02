# ST Reborn (mobile)

A small Android and iOS app for [STR (SoundTouch Reborn)](https://st-reborn.de).
It does two things:

1. **Finds the STR speakers on your local network**, natively, with several
   discovery mechanisms running side by side.
2. **Opens the chosen speaker's phone page** (the remote control the STR
   agent already serves at `http://<speaker>:<port>/`) in a web view.

The phone page is not reimplemented here. Everything you can do with a
speaker is whatever its agent's phone page offers; this app makes getting
there one tap instead of typing an address.

> "SoundTouch" and "Bose" are registered trademarks of Bose Corporation.
> ST Reborn is an unofficial, community-built project, not affiliated with,
> endorsed by, or authorized by Bose. It is provided as-is, without warranty
> of any kind, and you use it at your own risk. See [NOTICE](NOTICE).

Status: first version, built and unit-tested on a development machine,
**not yet run on a phone or against a real speaker**. The application id /
bundle id is `de.streborn.app` (Google Play and the App Store), the store
name is "ST Reborn".

## What the app does

- **Speaker list** (native Flutter UI): every speaker found, with its name,
  model (when the agent reports one) and address. Speakers remembered from
  earlier sessions show at once, dimmed and marked "Last seen ...", until they
  answer again. Pull to refresh or the refresh button searches again;
  "Add speaker" takes an address by hand; About carries the legal notice and
  the open-source licences.
- **Speaker screen**: the agent's phone page in a web view, with a back
  button to switch speakers and a reload button. The phone's own Back key
  first undoes the innermost step on the page (`window.strBack()`: an open
  menu or editor, a library folder, a tab). Links to other speakers
  (the phone page has its own speaker switcher) stay in the app; anything on
  the internet opens in the system browser. The web view's user agent ends
  with `STRebornApp/<version>`, so the phone page knows it runs inside the
  app and leaves out its "Add to Home screen" tip and its logo tile. The
  page's `confirm()`, `alert()` and `prompt()` show as native dialogs (restart,
  updates and the Deezer disconnect ask first), its diagnostic file goes to
  the system share sheet (`page_bridge.dart`: an injected script turns the
  page's blob download into a message on the `STRebornApp` JavaScript
  channel), and the donation card is hidden, since neither store allows
  donation links inside an app (newer agents hide it themselves; the
  injected CSS covers older ones, and donation links never open). Switching
  speaker on the page moves the title and the remembered last speaker along.
- **"STR is too old" hint**: when the speaker's agent reported a version
  below `minAgentVersion` (`lib/src/discovery/agent_version.dart`, today
  v1.17.0, the release that hides the donation card in the app and hardens
  the local API), a strip above the page says that a newer STR is available.
  Its button opens the page's own card (More > Software update) and installs
  nothing by itself. The user starts the update there, which works since v1.0.13
  (`firstSelfUpdateVersion`); for an older one the strip says that this one
  update needs the desktop app. A version that cannot be read, `1.0.0` of an
  unstamped build included, gets the button and no claim about its age. The
  strip never blocks the page, can be closed, and goes away once the speaker
  tells its page that it runs a newer STR. Versions compare by number only, so
  `v1.16.1-54-gabc1234` counts as 1.16.1 and `v1.17.0-dirty` as 1.17.0.
- **Siri and Shortcuts** (iPhone and iPad, iOS 16 or newer): play a station
  or a key, pause, resume, skip, switch a speaker on or off and change the
  volume, without opening the app. See "Siri and Shortcuts" below.
- **On a TV** (Google TV, Android TV, projectors, Fire TV with Fire OS): the
  same app, started from the TV's home screen. The remote's arrows move a blue
  frame over the speaker's page (`lib/src/ui/remote_nav.dart`, a script the app
  adds to the page), OK presses. The app opens its own dialog for a text field
  or a drop-down. `--dart-define=STR_TV=true` turns this on for a phone, to try
  it without a TV. Fire TV sticks with Vega OS cannot run Android apps.
- **Volume keys**: while a speaker's page is open, the phone's volume keys
  move the speaker's volume through the page's own stepper (a group or stereo
  pair moves together) and the new level shows for a moment. Android catches
  the keys in `MainActivity`; iOS has no event for them, so `VolumeKeys` in
  `AppDelegate.swift` watches the output volume and puts it back. Anywhere
  else, and in the background, the keys belong to the phone.
- **Start**: with more than one speaker the app always starts in the speaker
  list. A home with a single speaker gets its page directly if it answers
  within a few seconds. A stereo pair counts as one speaker, a speaker without
  STR does not count, and neither does one that was last seen more than 30
  days before the others (sold, packed away) until it answers again. So a
  speaker seen elsewhere, in a holiday flat for example, keeps the list for
  about 30 days, and so does the old entry of a speaker whose agent is too old
  to report an id and that got a new address. The app still remembers the
  speaker opened last.
- **First-run guide**: someone who installs the app before any speaker runs
  STR gets sent to the desktop app. When a full discovery round (including
  the subnet sweep) found no STR speaker and none is remembered, the list
  says that the app controls speakers that already run STR, that STR is put
  on them once with the free app for Windows, Mac or Linux, and offers a
  button to the website's download section (the German page in German, the
  English page in every other language), "Search again", and the usual "Add speaker". It is never shown
  while discovery is still running, and not when the phone has no Wi-Fi
  address (then the no-Wi-Fi hint shows instead). If the round saw stock
  SoundTouch speakers that do not run STR yet, the guide names them.

## Languages

The app speaks the twenty-one languages of the speaker's phone page, so the user
meets one language from the speaker list to the remote control: English,
German, Dutch, French, Spanish, Polish, Turkish, Arabic (right to left),
Japanese, Lithuanian, Latvian, Ukrainian, Chinese (Simplified and
Traditional), Portuguese (Brazil), Swedish, Danish, Norwegian, Finnish,
Italian and Czech. Each has
`lib/l10n/app_<lang>.arb` (the words follow the phone page's own
translations: speaker, update, desktop app), an `InfoPlist.strings` with the
local network prompt, an entry in `CFBundleLocalizations` (so WKWebView
reports the phone's real language to the page) and one in Android's
`res/xml/locales_config.xml` (the per-app language setting on Android 13+).
The app name "ST Reborn" is never translated. iOS and macOS have no
Lithuanian or Latvian system language, so the settings paths in those two
stay in English, as the Settings app shows them there.
`test/l10n_test.dart` checks that every file has every key with the same
placeholders, that the platform lists match, and that Arabic lays out right
to left. A new language needs all four places.

## Discovery design

Five mechanisms feed one list (`lib/src/discovery/`). They run in parallel
and are merged by the agent's identity, so a speaker reached three ways is
listed once.

| # | Mechanism | What it does |
|---|-----------|--------------|
| 1 | **mDNS / DNS-SD** (`mdns.dart`) | Browses `_streborn._tcp` and the legacy `_soundtouchstick._tcp` (agents from before the rename announce only the latter). Uses the [`nsd`](https://pub.dev/packages/nsd) plugin: Android's `NsdManager`, iOS's `NetServiceBrowser`, so the OS's own mDNS stack does the work and iOS's local network permission applies normally. The TXT record (`deviceID`, `boxDeviceID`, `model`, `friendlyName`, `version`, `build`) fills in names for older agents. A browse is bounded to 30 s per run. |
| 2 | **Peer expansion** (`discovery_controller.dart`) | Every agent that answers is asked once per run for `GET /api/peers` (its list of the other STR speakers it knows), and those addresses are probed. Agents know each other, so one hit usually yields the whole house, even where multicast is filtered. |
| 3 | **Subnet sweep** | The phone's own IPv4 /24 (read from the interface list, no plugin and no location permission needed): every host `.1` to `.254` except the phone's own address (the network and broadcast addresses are never in the list), probed on **both 8888 and 17008** with an 800 ms timeout and at most 24 requests in flight. Runs only when nothing answered 4 s after start, or right away on pull-to-refresh. Only RFC 1918 networks are swept, never a carrier network. |
| 4 | **Last known** (`speaker_store.dart`) | Speakers seen before are kept in `shared_preferences` (address, ids, name, model, agent version, last-seen time; at most 32), shown immediately, then re-verified. |
| 5 | **Manual entry** | `host` or `host:port`, also a pasted `http://...` phone page URL. Checked with the same probe as everything else. |

**Stock speakers (first-run guide only).** The speaker firmware itself
announces `_soundtouch._tcp` (some builds `_bose-soundtouch._tcp`, browsed
as well) and answers `GET :8090/info` with XML
(`<info deviceID=...><name>...</name><type>...</type>`). The same mDNS browse
also covers that type, and while the list is still empty the sweep also asks
`:8090/info` on each host. STR speakers run the same firmware underneath, so
both signals also come from them: every such speaker is first asked
`/api/agent/version` on 8888 and 17008, and goes onto the STR list when it
answers. Only a speaker without an agent is noted as stock, at most once per
host per run, and one whose address or device id is on the STR list is never
shown as stock (`lib/src/discovery/stock.dart`).

**What counts as a speaker.** Every candidate, from every mechanism, is
verified with `GET /api/agent/version`. A hit counts only if the answer is a
JSON object whose values are **all strings** (the agent emits a Go
`map[string]string`), with a non-empty `version` and at least one
STR-specific key (`build`, `boxHealth`, `presetRows`, `goLibrespot`,
`usbStick`, `internet`). A router, printer or NAS answering on 8888 is
therefore not listed.

**The port trap.** sm2 chassis serve the agent on 8888 directly; BCO /
whitelisted chassis (Portable, and the SoundTouch 20/30/Wave variants built
on that platform) only let 17008 in from the LAN, where a PREROUTING
redirect hands it to the agent. They still announce 8888 over mDNS. A probe
on the wrong port looks exactly like a dead speaker, so every probe tries the
hinted port first and then both 8888 and 17008.

**De-duplication** (`registry.dart`). Two sightings are the same speaker if
they share any device id (`deviceID` or `boxDeviceID`, normalised to upper
case without separators). Agents too old to report an id are matched by
host. Two different ids at the same address are two speakers: a router hands
a released address to the next speaker that asks, so an address alone proves
nothing.

## The deep-standby rule

SoundTouch speakers must be able to reach deep standby. An app that keeps
talking to a speaker all night prevents that; the desktop app had exactly
this bug (fixed in PR #2087 of the main repo). So this app:

- does **no background work at all**: no background fetch, no services, no
  periodic timers;
- **stops discovery** (mDNS browse, multicast lock, probes) as soon as the
  app is hidden, and also while a speaker's page is open;
- **blanks the web view** (replaces the page by `about:blank` with
  `location.replace`, which stops the phone page's own scripts and polling
  without adding a history entry, so Back never lands on the blank page)
  when the app is hidden, and loads the page again when it comes back;
- never polls speakers from the native side: discovery runs on start, on
  return to the foreground, on refresh, and the sweep only when nothing
  answered otherwise. The stock check on `:8090/info` is part of that one
  sweep, never repeated on its own.

## Siri and Shortcuts

`ios/Runner/Siri/` holds App Intents in the app target: no extension, no Siri
entitlement, no change to the bundle id's capabilities. They run without
Flutter, in the app's own process, so the app's local network permission and
ATS setting apply to them.

- `SpeakerBook.swift` reads the speaker list the Dart side stored
  (`flutter.speakers.v1` in `UserDefaults.standard`, written by
  `PrefsSpeakerStore`). `ios/RunnerTests/speakers.v1.json` is the contract:
  `test/siri_test.dart` checks that Dart writes it, `SiriTests.swift` that
  Swift reads it.
- `SpeakerClient.swift` makes the same calls as the phone page. It first asks
  `/api/agent/version` who answers at the stored address; if it is another
  device or none, one Bonjour search of 3.5 s looks for the speaker's id.
- `SpeakerIntents.swift` has the actions and error texts,
  `SpeakerShortcuts.swift` the phrases Siri knows without any setup (ten at
  most, each with the app's name and at most one parameter).
- The station names on the keys are read from the speakers when the app comes
  to the front and after the speaker's page in the app changed a key
  (`keyChangePath` in `page_bridge.dart`), and kept in `UserDefaults` (`siri.keys.v1`).
- Apple allows 1000 trigger phrases per app, and a phrase with a station or
  speaker in it counts once per name. `PhraseBudget` in `SpeakerBook.swift`
  keeps the total at 900 or less: six speakers with twelve stations each fit
  whole. Beyond that a station on several speakers is given to Siri once, and
  then the last names are left out. Whether the app's other names
  (`INAlternativeAppNames`) count again is unknown; that is still to be tried
  on an iPhone in a home with about 70 stations on the keys.
- "Play music", "Start playing music" and "Start the music" go to the resume
  action, like the phone page's Play button: what was paused goes on, a
  speaker that is off or has nothing loaded brings back what it played last,
  one that plays is left alone. If there is nothing to go on with, Siri says
  so for a speaker that is on; one that was off is only switched on.
- The app has no SiriKit media category, and only for apps with one does Apple
  promise that "Play some music in <app>" reaches them. Whether Siri gives
  such a sentence to another music app first can only be heard on a device.
- "WRTI" is enough for a key named "WRTI Classical", and "WDR 2" for
  "WDR 2 Rheinland" (`ShortName`, iOS 17 or newer), as long as no other station
  has the same in its name. "WDR2", "WDR 2" and last "WDR" are all given to Siri,
  as far as the phrase budget has room.
- The second row of keys is called 11, 22, 33, 44, 55 and 66 (`KeyName`), as
  on the speaker's display and in the other apps: 11 is key 1 pressed twice.
  The speaker itself is asked for slots 7 to 12. "Key 7", the former name,
  still works, and so do 8, 9, 10 and 12; the Shortcuts app lists them last.
  "Key 11" is slot 7 now. Where the name is shown it says "key 1 twice" as
  well, because the page of an older speaker calls that key "7 (1 ×2)".
- Phrases are translated in `AppShortcuts.strings`, everything else in
  `Localizable.strings`, in all 21 languages. Siri itself does not speak all
  of them (no Polish, Czech, Ukrainian, Lithuanian or Latvian); the Shortcuts app
  shows them anyway.
- CI reads the App Intents metadata out of the built app
  (`tool/check_app_intents.py`) and runs the Swift tests on a simulator.

Starting a saved group is left out: the speaker can take up to 75 s for it,
and iOS stops an action after about 30 s.

## Cleartext HTTP

STR agents serve plain HTTP on the LAN; a speaker has no certificate a phone
could trust.

- **Android**: `res/xml/network_security_config.xml` permits cleartext in the
  base config. Android's config cannot scope cleartext to IP ranges such as
  192.168.0.0/16, only to named domains, and speakers are reached by bare IP
  address. What keeps cleartext on the LAN is the app: it only builds URLs
  from discovered or typed addresses, and the web view's navigation policy
  (`lib/src/ui/navigation_policy.dart`) sends every link whose host is not a
  private, link-local or `.local` address to the system browser.
- **iOS**: ATS stays on, with `NSAllowsLocalNetworking` only. The Dart HTTP
  client used for discovery does not go through ATS at all. **To verify on a
  device**: if WKWebView refuses to load `http://<private IP>:8888/` despite
  that key, the fallback is `NSAllowsArbitraryLoadsInWebContent`, which is
  broader and would need its own justification in App Review.

## Permissions

- Android: `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`,
  `CHANGE_WIFI_MULTICAST_STATE`. The `nsd` plugin acquires a Wi-Fi multicast
  lock in `startDiscovery` and releases it in `stopDiscovery`; the app always
  stops discovery, so the lock is held only while browsing.
- iOS: `NSLocalNetworkUsageDescription` (English in `Info.plist`, every
  language in `ios/Runner/<lang>.lproj/InfoPlist.strings`) and `NSBonjourServices` listing
  `_streborn._tcp`, `_soundtouchstick._tcp`, `_soundtouch._tcp` and
  `_bose-soundtouch._tcp` (the last two only to name stock speakers in the
  first-run guide; `test/platform_config_test.dart` checks the list against
  the code). iOS asks for local network access on first use. Without it iOS
  blocks every LAN connection, so the app finds nothing. iOS has no API to
  read that permission, so `StrPlatform` in `ios/Runner/AppDelegate.swift`
  runs a short Bonjour browse (`NWBrowser`, at most 60 s, stopped with the
  discovery run): a browser waiting with `kDNSServiceErr_PolicyDenied`
  means refused, and the list then names the settings path (with an "Open
  Settings" button on an iPhone); a later "ready" or a result means the user
  just allowed it, and discovery starts again by itself.
- Wi-Fi hint: on mobile data only, or on no network, the list and a speaker's
  page say so at once and offer Android's Wi-Fi settings (Apple has no public
  way there, so the text names the path). Wi-Fi, a cable, a VPN (also over
  mobile data), the phone's own hotspot and anything unclear mean no hint, and
  so does a speaker that answers. Whether there is internet does not matter.
  Android's `NetworkCallback` (`Networks.kt`) and iOS' `NWPathMonitor` report
  changes, also when Android moves the app's traffic from mobile data to a new
  Wi-Fi, which it does only after checking it; then the search starts again.
  When Android reports a sign-in page on the Wi-Fi
  (`NET_CAPABILITY_CAPTIVE_PORTAL`: a train, a hotel) and no speaker has
  answered, a second hint says so while the search goes on, because a home
  router can look like that during an outage. iOS does not tell an app.
  `lib/src/platform/home_network.dart` decides. No permission beyond
  the ones above. On Apple systems a VPN is a tunnel interface with an IPv4
  address: the tunnels iOS keeps for itself normally carry none.
- Empty states: on a device without a private IPv4 address on Wi-Fi or
  Ethernet (mobile data only, Apple's IPv6-only review network) the
  first-run guide still shows, with the Wi-Fi hint, or a neutral "not on a
  home network" note where that does not apply.
  A VPN interface with an IPv4 address adds a VPN hint.
- iPad app on a Mac: the same channel reports
  `ProcessInfo.isiOSAppOnMac`, and the hints then say "this Mac", "network"
  instead of "Wi-Fi", and System Settings > Privacy & Security > Local
  Network.

## Privacy

No analytics, no tracking, no ads. The app talks to
addresses on your local network and nothing else; the only internet links it
opens (in the browser) are st-reborn.de from the About screen and the
website's download section from the first-run guide. "Send feedback by
mail" on the About screen opens the mail app with the app version and the
system filled in; nothing is sent until the user sends it.

After a crash the app keeps a short report on the device (where in the code it
happened, app version, system, device model) and offers once, at the next
start, to put it into a mail. Saying no deletes it. `docs/CRASHES.md` says how
to read one.

## App Store note (guideline 4.2)

Apple's App Store Review Guideline 4.2 (minimum functionality) can reject an
app that is mostly a web view around a website. What argues against that
here is the native part: on-device discovery of the user's own hardware over
mDNS, peer lists and a subnet sweep, a native speaker list with remembered
speakers and manual entry, and a page that is served by a device on the
user's LAN rather than a website. That is an argument, not a guarantee; a
reviewer may still ask for more native functionality (for example native
playback controls or preset buttons using the agent's API).

## Building

Requirements: Flutter stable (built with Flutter 3.50.4 / Dart 3.14.4), JDK
17 and the Android SDK for Android; a Mac with Xcode for iOS.

```sh
flutter pub get          # also generates lib/l10n/app_localizations*.dart
flutter analyze
flutter test
```

### Android SDK licences (one-time, needs the maintainer)

The Android SDK packages (platform, build-tools, platform-tools) can only be
installed after their licence terms are accepted, and accepting them is the
maintainer's decision, so the development machine has only the command-line
tools so far. Review and accept them with:

```sh
flutter doctor --android-licenses
```

(equivalently `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat --licenses`).
Then:

```sh
flutter doctor                 # should show the Android toolchain as OK
flutter build apk --debug      # Gradle fetches the SDK packages it needs
flutter run                    # with a phone connected via USB debugging
```

### iOS

On a Mac: `flutter build ios`, or open `ios/Runner.xcworkspace` in Xcode,
set the signing team and run on a device. The project already carries the
bundle id, display name, local network strings (all twenty-one languages), Bonjour service
types and the ATS exception.

## Project layout

```
lib/
  main.dart                       entry point
  l10n/app_<lang>.arb             UI strings (twenty-one languages); the Dart
                                  files next to them are generated
  src/app.dart                    MaterialApp, theme (M3, light/dark), wiring
  src/discovery/
    agent_info.dart               /api/agent/version + TXT parsing, STR check
    agent_version.dart            minimum agent version, version compare
    address.dart                  ports, manual address parsing, /24 list
    prober.dart                   HTTP probes, /api/peers, bounded concurrency
    mdns.dart                     DNS-SD browse via nsd
    registry.dart                 merged, de-duplicated speaker list
    stock.dart                    stock SoundTouch speakers (:8090/info)
    speaker.dart                  speaker model
    speaker_store.dart            shared_preferences persistence
  src/platform/
    home_network.dart             on a network a speaker can be on?
    device_platform.dart          iPhone / Mac / Android, networks, local network
                                  permission, the app's own channel
    discovery_controller.dart     runs the five mechanisms
  src/ui/
    speaker_list_screen.dart      native list, refresh, manual add, auto-open
    speaker_screen.dart           web view, lifecycle blank-out, JS dialogs
    wifi_hint.dart                "This phone is not on Wi-Fi"
    page_bridge.dart              injected script, file channel, donations
    navigation_policy.dart        what stays in the web view
    add_speaker_dialog.dart
    about_screen.dart             legal notice, licences
test/                             unit and widget tests (no network)
```

Tests use only documentation addresses (192.0.2.x) and placeholder ids; the
exceptions are the RFC 1918 range-boundary test, which needs private-range
values by definition, and the speaker-switch test, which needs a private
address (10.0.0.x) because only LAN hosts stay in the web view.

## Dependencies

Kept few and well known.

| Package | Purpose | Licence |
|---------|---------|---------|
| `flutter`, `flutter_localizations` (SDK) | framework, localisation | BSD-3-Clause |
| [`material_ui`](https://pub.dev/packages/material_ui) | Material 3 widgets (moved out of the framework in recent Flutter) | BSD-3-Clause |
| [`in_app_review`](https://pub.dev/packages/in_app_review) | the stores' own review dialog | MIT |
| [`intl`](https://pub.dev/packages/intl) | message formatting, dates | BSD-3-Clause |
| [`http`](https://pub.dev/packages/http) | probes to the agents | BSD-3-Clause |
| [`nsd`](https://pub.dev/packages/nsd) | mDNS / DNS-SD browsing via the platform APIs | MIT |
| [`shared_preferences`](https://pub.dev/packages/shared_preferences) | remembered speakers, last chosen speaker | BSD-3-Clause |
| [`webview_flutter`](https://pub.dev/packages/webview_flutter) | the phone page | BSD-3-Clause |
| [`url_launcher`](https://pub.dev/packages/url_launcher) | opening st-reborn.de and non-LAN links in the browser | BSD-3-Clause |
| [`share_plus`](https://pub.dev/packages/share_plus) | the system share sheet for the page's diagnostic file | BSD-3-Clause |
| `flutter_test`, [`flutter_lints`](https://pub.dev/packages/flutter_lints) (dev only) | tests, lints | BSD-3-Clause |
| [`webview_flutter_platform_interface`](https://pub.dev/packages/webview_flutter_platform_interface) (dev only) | a stand-in web view for the store screenshots (`screenshots/`) | BSD-3-Clause |

`nsd` was chosen over a pure-Dart mDNS client (`multicast_dns`) because it
uses the OS's mDNS stack: on iOS that is the supported path through the local
network permission and `NSBonjourServices`, and on Android it avoids binding
port 5353 next to the system responder. The phone's own address comes from
`dart:io`'s interface list instead of `network_info_plus`, one dependency
fewer.

## Licence

Apache License 2.0, the same as the main STR repository. See
[LICENSE](LICENSE) and [NOTICE](NOTICE).
