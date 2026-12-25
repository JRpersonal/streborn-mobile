"""Writes the texts of both store listings into fastlane/metadata/.

    python tool/store_texts.py           write them
    python tool/store_texts.py --check   only say whether they are up to date

One source per language, store/texts/<app language>.txt, so the App Store and
Google Play never say different things. store/languages.json maps each app
language to the stores' own codes (the App Store has no Lithuanian or
Latvian). A line that starts with [apple] goes to the App Store only. Texts
over a store's length limit stop the run.
"""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = "https://st-reborn.de"
PRIVACY_DE = SITE + "/de/datenschutz/"


def read(app):
    with open(os.path.join(ROOT, "store", "texts", app + ".txt"),
              encoding="utf-8") as f:
        parts = re.split(r"^\[(\w+)\]\n", f.read(), flags=re.M)
    return {k: v.strip() for k, v in zip(parts[1::2], parts[2::2])}


def main():
    check = "--check" in sys.argv
    with open(os.path.join(ROOT, "store", "languages.json"), encoding="utf-8") as f:
        languages = json.load(f)
    bad = []
    for lang in languages:
        t = read(lang["app"])
        play = re.sub(r"^\[apple\].*\n", "", t["description"], flags=re.M)
        apple = t["description"].replace("[apple]", "")
        web = SITE if lang["app"] == "en" else "%s/%s/" % (SITE, lang["web"])
        files = {
            "android/%s/title.txt" % lang["play"]: ("ST Reborn", 30),
            "android/%s/short_description.txt" % lang["play"]: (t["short"], 80),
            "android/%s/full_description.txt" % lang["play"]: (play, 4000),
        }
        if lang["appstore"]:
            for name, text, limit in [
                ("name", "ST Reborn", 30),
                ("subtitle", t["subtitle"], 30),
                ("keywords", t["keywords"], 100),
                ("promotional_text", t["promo"], 170),
                ("description", apple, 4000),
                ("support_url", SITE, 200),
                ("marketing_url", web, 200),
                ("privacy_url", PRIVACY_DE if lang["app"] == "de"
                 else SITE + "/privacy/", 200),
            ]:
                files["ios/%s/%s.txt" % (lang["appstore"], name)] = (text, limit)
        for name, (text, limit) in files.items():
            if len(text) > limit:
                bad.append("%s: %d characters, at most %d" % (name, len(text), limit))
            path = os.path.join(ROOT, "fastlane", "metadata", *name.split("/"))
            text += "\n"
            old = None
            if os.path.exists(path):
                with open(path, encoding="utf-8") as f:
                    old = f.read()
            if old == text:
                continue
            if check:
                bad.append(name + " is not up to date, run tool/store_texts.py")
                continue
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
    if bad:
        sys.exit("\n".join(bad))
    print("store texts: %d languages" % len(languages))


if __name__ == "__main__":
    main()
