#!/usr/bin/env python3
"""Check the universal APK Google Play made, and prepare its GitHub release.

    python tool/play_apk.py play.apk --version-code 123 --out dist

Run by .github/workflows/apk.yml after `fastlane android apk` downloaded the
file. Writes into --out: ST-Reborn-Android.apk, its .sha256 and notes.md (the
release text), and hands tag and title to the workflow (GITHUB_OUTPUT).

It stops when the package name, the build number or the signing certificate
is not the expected one. Needs aapt2 and apksigner from the Android SDK
(ANDROID_HOME) and Java. See docs/RELEASING.md, "APK without Google Play".
"""

from __future__ import annotations

import argparse
import hashlib
import os
import pathlib
import re
import shutil
import subprocess
import sys
import zipfile

PACKAGE = "de.streborn.app"

# SHA-256 of the certificates Google Play signs the app with (public; Play
# Console > Protected with Play > App signing, compared on 2026-12-26). Google
# changed the key on the app's first day, so an APK carries all of them:
# older Android versions check the first one, newer ones the current one.
# Phones take an update only with the same certificates.
PLAY_CERTS_SHA256 = {
    "first": "266e350b48440c07695004e645b44b927461ce3cb8ae6751055b308dd20a2727",
    "current": "2e723656f1ac652f284b8d1c12926239e43365e7b245b4f878763af448dcbe18",
    "post-quantum": "02663f24d0b52789b9fd0c1d158657f0b118d2ed3c5cfbc65a858b53ab287fcd",
}

# The upload key's certificate. An APK that carries it did not come from Play.
UPLOAD_CERT_SHA256 = "6ba1e1bcb47847658232b01f3ebef579fc4a30eec250add8cdf58e17381f5a02"

APK_NAME = "ST-Reborn-Android.apk"

# minSdkVersion -> the Android version users know, for the release text.
ANDROID = {24: "7", 26: "8", 27: "8.1", 28: "9", 29: "10", 30: "11", 31: "12"}

NOTES = """\
ST Reborn {version} (build {code}) for Android phones and tablets without Google Play. If you have Google Play, better install the app from there, because then it updates by itself.

- **Needs** Android {android} or newer, and speakers that already run STR ([st-reborn.de](https://st-reborn.de)).
- **Install:** download `{apk}` below, open it and allow the installation when Android asks.
- **No automatic updates.** Look here for a new version now and then and install it over the old one. Or let the free app [Obtainium](https://github.com/ImranR98/Obtainium) do it: add the address `https://github.com/{repo}` there.

It is the same app as on Google Play, signed by Google with the same key.

---

**Deutsch**

ST Reborn {version} (Build {code}) für Android-Handys und -Tablets ohne Google Play. Wer Google Play hat, installiert die App besser dort, denn dann aktualisiert sie sich von selbst.

- **Voraussetzung:** Android {android} oder neuer und Lautsprecher, auf denen STR schon läuft ([st-reborn.de](https://st-reborn.de/de/)).
- **Installieren:** unten `{apk}` herunterladen, öffnen und die Installation erlauben, wenn Android danach fragt.
- **Keine automatischen Updates.** Ab und zu hier nach einer neuen Version schauen und sie über die alte installieren. Oder die kostenlose App [Obtainium](https://github.com/ImranR98/Obtainium) übernimmt das: dort die Adresse `https://github.com/{repo}` hinzufügen.

Es ist dieselbe App wie bei Google Play, von Google mit demselben Schlüssel signiert.

---

SHA-256 of the file: `{sha256}`
SHA-256 of the signing certificates: `{first}` (older Android versions), `{current}` (newer ones)

"SoundTouch" and "Bose" are registered trademarks of Bose Corporation. ST Reborn is an unofficial, community-built project, not affiliated with, endorsed by, or authorized by Bose. It is provided as-is, without warranty of any kind.
"""


def fail(message: str) -> None:
    # One line, so that GitHub shows all of it as the error of the run.
    sys.exit(f"::error::{message}")


def sdk_tool(name: str) -> str:
    """The newest build-tools' copy of an Android SDK tool."""
    root = pathlib.Path(os.environ.get("ANDROID_HOME", "")) / "build-tools"
    found = [p for p in root.glob(f"*/{name}") if p.is_file()]
    if not found:
        fail(f"{name} not found under ANDROID_HOME/build-tools")
    return str(max(found, key=lambda p: [int(n) for n in re.findall(r"\d+", p.parent.name)]))


def run(*command: str) -> str:
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8")
    if done.returncode != 0:
        fail(f"{pathlib.Path(command[0]).name} failed: " + " ".join((done.stderr or done.stdout).split()))
    return done.stdout


def parse_badging(text: str) -> tuple[str, str, str, int]:
    """(package, version code, version name, minSdkVersion) from aapt2."""
    package = re.search(r"^package: name='([^']*)' versionCode='([^']*)' versionName='([^']*)'", text, re.M)
    sdk = re.search(r"^(?:minSdkVersion|sdkVersion):'(\d+)'", text, re.M)
    if not package or not sdk:
        fail("Cannot read package and version from the APK")
    return package[1], package[2], package[3], int(sdk[1])


def parse_certs(text: str) -> set[str]:
    """The signing certificates' SHA-256 from apksigner (not the source stamp's)."""
    lines = [line for line in text.splitlines() if "source stamp" not in line.lower()]
    return set(re.findall(r"certificate SHA-256 digest: *([0-9a-f]{64})", "\n".join(lines)))


def check_certs(certs: set[str]) -> None:
    if UPLOAD_CERT_SHA256 in certs:
        fail("The APK carries the upload key, so it is not the one Google Play signed")
    expected = set(PLAY_CERTS_SHA256.values())
    if certs != expected:
        fail(
            f"Wrong signing certificates: found {sorted(certs)}, expected {sorted(expected)}. "
            "Phones could refuse the update; compare with Play Console > App signing"
        )


def check_contents(apk: pathlib.Path) -> None:
    """All phones covered, and no Play installer check inside."""
    with zipfile.ZipFile(apk) as z:
        names = z.namelist()
        for abi in ("arm64-v8a", "armeabi-v7a"):
            if f"lib/{abi}/libapp.so" not in names:
                fail(f"The APK has no code for {abi}, so it is not the universal one")
        # Play's "automatic protection" makes an app that was not installed
        # by Google Play send its user there: useless without Google Play.
        if any("pairip" in n for n in names) or any(
            b"com/pairip" in z.read(n) for n in names if re.fullmatch(r"classes\d*\.dex", n)
        ):
            fail("Play's automatic protection is in this APK; turn it off in Play Console and upload a new build")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("apk", type=pathlib.Path)
    p.add_argument("--version-code", required=True, help="the build number the APK must have")
    p.add_argument("--out", type=pathlib.Path, default=pathlib.Path("dist"))
    args = p.parse_args()

    package, code, version, min_sdk = parse_badging(run(sdk_tool("aapt2"), "dump", "badging", str(args.apk)))
    print(f"{package} {version} (build {code}), minSdkVersion {min_sdk}")
    if package != PACKAGE:
        fail(f"Wrong package {package}, expected {PACKAGE}")
    if code != args.version_code:
        fail(f"Wrong build number {code}, expected {args.version_code}")
    if not re.fullmatch(r"\d+(\.\d+)*", version):
        fail(f"Unexpected version name {version}")
    if min_sdk not in ANDROID:
        fail(f"No Android version known for minSdkVersion {min_sdk}; add it to ANDROID in tool/play_apk.py")
    check_contents(args.apk)
    check_certs(parse_certs(run(sdk_tool("apksigner"), "verify", "--print-certs", str(args.apk))))

    args.out.mkdir(parents=True, exist_ok=True)
    target = args.out / APK_NAME
    shutil.copyfile(args.apk, target)
    sha256 = hashlib.sha256(target.read_bytes()).hexdigest()
    (args.out / f"{APK_NAME}.sha256").write_text(f"{sha256}  {APK_NAME}\n", encoding="utf-8", newline="\n")
    notes = NOTES.format(
        version=version, code=code, android=ANDROID[min_sdk], apk=APK_NAME, sha256=sha256,
        first=PLAY_CERTS_SHA256["first"], current=PLAY_CERTS_SHA256["current"],
        repo=os.environ.get("GITHUB_REPOSITORY", "JRpersonal/streborn-mobile"),
    )
    (args.out / "notes.md").write_text(notes, encoding="utf-8", newline="\n")
    print(f"sha256 {sha256}")
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a", encoding="utf-8", newline="\n") as f:
            # The build number is in the tag because two builds can have the
            # same version, and Obtainium tells releases apart by the tag.
            f.write(f"tag=android-v{version}-{code}\ntitle=ST Reborn for Android {version} (build {code})\n")


if __name__ == "__main__":
    main()
