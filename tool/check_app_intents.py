"""Checks a built Runner.app for the Siri actions (ios/Runner/Siri).

Usage: python3 tool/check_app_intents.py path/to/Runner.app

Xcode writes what Siri and the Shortcuts app get to know about the app into
Metadata.appintents. A build where that step was skipped looks fine and has no
Siri actions at all, so CI reads the result here. It also checks that
AppIntents is linked weakly: the app still starts on iOS 15, which has no such
framework.
"""

import json
import pathlib
import plistlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SIRI = ROOT / "ios" / "Runner" / "Siri"


def main() -> int:
    app = pathlib.Path(sys.argv[1])
    errors = []

    data = json.loads((app / "Metadata.appintents" / "extract.actionsdata").read_text("utf-8"))
    actions = set(data.get("actions", {}))
    code = (SIRI / "SpeakerIntents.swift").read_text("utf-8")
    wanted = set(re.findall(r"struct (\w+Intent): AppIntent", code))
    print("actions:", ", ".join(sorted(actions)))
    if actions != wanted:
        errors.append(f"actions in the build differ from the code: {sorted(actions ^ wanted)}")

    shortcuts = data.get("autoShortcuts", [])
    phrases = [p["key"] if isinstance(p, dict) else p
               for s in shortcuts for p in s.get("phraseTemplates", [])]
    code = (SIRI / "SpeakerShortcuts.swift").read_text("utf-8")
    want_shortcuts = code.count("AppShortcut(\n")
    want_phrases = len(re.findall(r'^\s+".*applicationName\).*",$', code, re.M))
    print(f"app shortcuts: {len(shortcuts)}, phrases: {len(phrases)}")
    for p in phrases:
        print("  ", p)
    if len(shortcuts) != want_shortcuts or len(phrases) != want_phrases:
        errors.append(f"expected {want_shortcuts} app shortcuts with {want_phrases} phrases")

    for lproj in sorted((ROOT / "ios" / "Runner").glob("*.lproj")):
        if lproj.name == "Base.lproj":
            continue
        for table in ("AppShortcuts", "Localizable"):
            built = app / lproj.name / f"{table}.strings"
            lines = (lproj / f"{table}.strings").read_text("utf-8").splitlines()
            count = sum(line.startswith('"') for line in lines)
            found = len(plistlib.loads(built.read_bytes())) if built.exists() else 0
            if found != count:
                errors.append(f"{lproj.name}/{table}.strings: {found} of {count} texts in the app")

    links = subprocess.run(["otool", "-l", str(app / "Runner")], check=True,
                           capture_output=True, text=True).stdout
    kind = re.search(r"cmd (LC_LOAD\w*DYLIB)\n[^\n]*\n\s+name \S*AppIntents\.framework", links)
    print("AppIntents is linked with", kind[1] if kind else "nothing")
    if not kind or kind[1] != "LC_LOAD_WEAK_DYLIB":
        errors.append("AppIntents must be linked weakly, or the app cannot start on iOS 15")

    for e in errors:
        print(f"::error::{e}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
