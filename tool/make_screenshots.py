"""Regenerates the store screenshots for Google Play and the App Store (iPhone).

Usage (from the repository root; needs Pillow, Node, Flutter, and a checkout
of the main STR repository with its screenshot harness installed):

    python tool/make_screenshots.py [--str-repo ../streborn] [--skip-page]

Three steps:

 1. node tool/shoot_phone_page.mjs: captures the speaker's phone page (the
    page the app shows in its web view) with Playwright, from the main
    repository's demo data, at each device's web view size.
    -> build/store-shots/page/   (skipped with --skip-page)
 2. flutter test screenshots/: renders the real app screens with demo
    speakers at each store size, the captured page standing in for the web
    view. -> build/store-shots/raw/
 3. Flattens every PNG to 24-bit RGB (both stores reject or dislike alpha),
    checks the sizes, writes store/screenshots/<device>/<lang>/NN-name.png
    and copies them where fastlane looks for them:
      fastlane/metadata/android/<lang>/images/phoneScreenshots/NN-name.png
      fastlane/screenshots/<lang>/<device>-NN-name.png   (deliver tells
      the device by resolution)

The feature graphic is separate: tool/make_feature_graphic.py.
"""

import argparse
import glob
import os
import shutil
import subprocess
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "build", "store-shots", "raw")
OUT = os.path.join(ROOT, "store", "screenshots")
FASTLANE = os.path.join(ROOT, "fastlane")

# Folder -> exact pixel size. Keep in step with
# screenshots/store_screenshots_test.dart and tool/shoot_phone_page.mjs.
DEVICES = {
    "android": (1080, 1920),
    "iphone-6.9": (1320, 2868),
}
LANGS = ["en-US", "de-DE"]
SHELL = os.name == "nt"  # flutter and node are .bat/.cmd shims on Windows


def run(cmd):
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=ROOT, check=True, shell=SHELL)


def clear_png(folder):
    os.makedirs(folder, exist_ok=True)
    for f in glob.glob(os.path.join(folder, "*.png")):
        os.remove(f)


def finish():
    for lang in LANGS:
        clear_png(os.path.join(FASTLANE, "metadata", "android", lang,
                               "images", "phoneScreenshots"))
        clear_png(os.path.join(FASTLANE, "screenshots", lang))
    count = 0
    for device, size in DEVICES.items():
        for lang in LANGS:
            src_dir = os.path.join(RAW, device, lang)
            shots = sorted(glob.glob(os.path.join(src_dir, "*.png")))
            if not shots:
                sys.exit("no screenshots in %s" % src_dir)
            dest = os.path.join(OUT, device, lang)
            clear_png(dest)
            for src in shots:
                name = os.path.basename(src)
                img = Image.open(src)
                if img.size != size:
                    sys.exit("%s is %s, expected %s" % (src, img.size, size))
                rgb = Image.new("RGB", img.size, (255, 255, 255))
                rgb.paste(img.convert("RGBA"), mask=img.convert("RGBA"))
                out = os.path.join(dest, name)
                rgb.save(out, optimize=True)
                if device == "android":
                    copy = os.path.join(FASTLANE, "metadata", "android", lang,
                                        "images", "phoneScreenshots", name)
                else:
                    copy = os.path.join(FASTLANE, "screenshots", lang,
                                        "%s-%s" % (device, name))
                shutil.copyfile(out, copy)
                count += 1
    print("wrote %d screenshots to %s (and fastlane/)" % (
        count, os.path.relpath(OUT, ROOT)))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--str-repo", default=os.path.join(ROOT, "..", "streborn"),
                    help="checkout of the main STR repository (read only)")
    ap.add_argument("--skip-page", action="store_true",
                    help="reuse build/store-shots/page/ from an earlier run")
    args = ap.parse_args()

    if not args.skip_page:
        run(["node", "tool/shoot_phone_page.mjs", os.path.abspath(args.str_repo)])
    shutil.rmtree(RAW, ignore_errors=True)
    run(["flutter", "test", "screenshots/"])
    finish()


if __name__ == "__main__":
    main()
