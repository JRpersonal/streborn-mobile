"""Makes the store pictures: every store language, phones and tablets.

Usage (from the repository root; needs Pillow, Node, Flutter, and a checkout
of the main STR repository with its screenshot harness installed; Windows,
for the Arabic, Japanese and Chinese fonts):

    python tool/make_screenshots.py [--str-repo ../streborn] [--skip-page]
    python tool/make_screenshots.py --publish

Steps:

 1. node tool/shoot_phone_page.mjs: captures the speaker's phone page (the
    page the app shows in its web view) with Playwright, from the main
    repository's demo data, at each device's web view size.
    -> build/store-shots/page/   (skipped with --skip-page)
 2. flutter test screenshots/, once per script: renders the real app screens
    with demo speakers at each store size, the captured page standing in for
    the web view. -> build/store-shots/raw/
 3. Turns every picture into a JPEG without alpha, checks the sizes, and lays
    them out in build/store-media/ the way fastlane reads them:
      android/<lang>/images/{phone,sevenInch,tenInch}Screenshots/NN-name.jpg
      ios/<lang>/<device>-NN-name.jpg   (deliver tells the device by size)
    plus android/<lang>/images/featureGraphic.png (make_feature_graphic.py).

Some 550 pictures do not belong into the history of this repository:
--publish puts build/store-media/ onto the branch store-media, as its only
commit. The "listing" run of release.yml takes them from there.
"""

import argparse
import glob
import json
import os
import shutil
import subprocess
import sys

from PIL import Image

import make_feature_graphic

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "build", "store-shots", "raw")
OUT = os.path.join(ROOT, "build", "store-media")
BRANCH = "store-media"

# Folder -> exact pixel size and Google's folder name (None: App Store). Keep
# in step with screenshots/store_screenshots_test.dart and
# tool/shoot_phone_page.mjs.
DEVICES = {
    "android": ((1080, 1920), "phoneScreenshots"),
    "android-7in": ((1200, 1920), "sevenInchScreenshots"),
    "android-10in": ((1600, 2560), "tenInchScreenshots"),
    "iphone-6.9": ((1320, 2868), None),
    "ipad-13": ((2064, 2752), None),
}
SHOTS = 6
SHELL = os.name == "nt"  # flutter and node are .bat/.cmd shims on Windows

with open(os.path.join(ROOT, "store", "languages.json"), encoding="utf-8") as f:
    LANGUAGES = json.load(f)


def run(cmd):
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=ROOT, check=True, shell=SHELL)


def render():
    for font in dict.fromkeys(l["font"] or "" for l in LANGUAGES):
        env = dict(os.environ, STR_SHOT_FONT=font)
        print("+ flutter test screenshots/  font:", font or "Roboto", flush=True)
        subprocess.run(["flutter", "test", "--no-pub", "screenshots/"],
                       cwd=ROOT, check=True, shell=SHELL, env=env)


def finish():
    shutil.rmtree(OUT, ignore_errors=True)
    count = 0
    for device, (size, play_folder) in DEVICES.items():
        for lang in LANGUAGES:
            if play_folder:
                dest = os.path.join(OUT, "android", lang["play"], "images",
                                    play_folder)
                prefix = ""
            elif lang["appstore"]:
                dest = os.path.join(OUT, "ios", lang["appstore"])
                prefix = device + "-"
            else:
                continue
            src_dir = os.path.join(RAW, device, lang["app"])
            shots = sorted(glob.glob(os.path.join(src_dir, "*.png")))
            if len(shots) != SHOTS:
                sys.exit("%d screenshots in %s, expected %d"
                         % (len(shots), src_dir, SHOTS))
            os.makedirs(dest, exist_ok=True)
            for src in shots:
                img = Image.open(src)
                if img.size != size:
                    sys.exit("%s is %s, expected %s" % (src, img.size, size))
                rgba = img.convert("RGBA")
                rgb = Image.new("RGB", img.size, (255, 255, 255))
                rgb.paste(rgba, mask=rgba)
                name = os.path.splitext(os.path.basename(src))[0]
                rgb.save(os.path.join(dest, prefix + name + ".jpg"),
                         quality=90, subsampling=0, optimize=True)
                count += 1
    make_feature_graphic.main(OUT)
    print("wrote %d screenshots to %s" % (count, os.path.relpath(OUT, ROOT)))


def publish():
    if not os.path.isdir(os.path.join(OUT, "ios")):
        sys.exit("no pictures in %s, run without --publish first" % OUT)
    def ask(*args):
        return subprocess.run(["git", *args], cwd=ROOT, check=True,
                              capture_output=True, text=True).stdout.strip()

    url = ask("remote", "get-url", "origin")
    shutil.rmtree(os.path.join(OUT, ".git"), ignore_errors=True)
    for cmd in (["init", "-q", "-b", BRANCH],
                ["config", "core.autocrlf", "false"],
                # The author this repository commits with, not the PC's.
                ["config", "user.name", ask("config", "user.name")],
                ["config", "user.email", ask("config", "user.email")],
                ["add", "."],
                ["commit", "-q", "-m", "Store pictures (tool/make_screenshots.py)"],
                ["push", "-q", "--force", url, BRANCH]):
        subprocess.run(["git"] + cmd, cwd=OUT, check=True)
    print("published to the branch", BRANCH)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--str-repo", default=os.path.join(ROOT, "..", "streborn"),
                    help="checkout of the main STR repository (read only)")
    ap.add_argument("--skip-page", action="store_true",
                    help="reuse build/store-shots/page/ from an earlier run")
    ap.add_argument("--publish", action="store_true",
                    help="push build/store-media/ to the branch " + BRANCH)
    args = ap.parse_args()
    if args.publish:
        publish()
        return

    if not args.skip_page:
        run(["node", "tool/shoot_phone_page.mjs", os.path.abspath(args.str_repo)])
    shutil.rmtree(RAW, ignore_errors=True)
    render()
    finish()


if __name__ == "__main__":
    main()
