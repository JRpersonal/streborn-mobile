"""Generates the app icons from the desktop app's icon.

Usage (from the repository root, with Pillow installed):

    python tool/make_icons.py <path to appicon.png>

The source is desktop-app/build/appicon.png of the main STR repository: a
1024x1024 rounded square on a transparent background. Writes

  * Android legacy launcher icons (mipmap-*/ic_launcher.png, rounded square
    as in the source),
  * Android adaptive icon foregrounds (mipmap-*/ic_launcher_foreground.png);
    the background is the colour resource ic_launcher_background,
  * every PNG that ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json
    names, full-bleed and without an alpha channel (iOS masks the corners
    itself and rejects icons with alpha),
  * store/play-icon-512.png and store/app-store-icon-1024.png.
"""

import json
import os
import sys

from PIL import Image

# The icon's background colour (sampled from the source).
BACKGROUND = (27, 38, 54)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
IOS_SET = os.path.join(
    ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
STORE = os.path.join(ROOT, "store")

# Launcher icon edge in px per density (48 dp), adaptive layer (108 dp).
DENSITIES = {
    "mdpi": 1.0,
    "hdpi": 1.5,
    "xhdpi": 2.0,
    "xxhdpi": 3.0,
    "xxxhdpi": 4.0,
}

# How large the full-bleed icon is drawn on the 108 dp adaptive canvas. At
# 0.74 (80 dp) the glyph, including the round caps of the line, stays inside
# the 66 dp safe zone, and the square still covers the 72 dp viewport.
ADAPTIVE_SCALE = 0.74


def full_bleed(src):
    """The source with its transparent corners filled: an opaque square."""
    out = Image.new("RGBA", src.size, BACKGROUND + (255,))
    out.alpha_composite(src)
    return out


def resized(img, edge):
    return img.resize((edge, edge), Image.LANCZOS)


def save_rgb(img, path):
    img.convert("RGB").save(path, optimize=True)


def main(src_path):
    src = Image.open(src_path).convert("RGBA")
    if src.size != (1024, 1024):
        sys.exit("expected a 1024x1024 source, got %s" % (src.size,))
    square = full_bleed(src)

    for name, factor in DENSITIES.items():
        folder = os.path.join(RES, "mipmap-" + name)
        os.makedirs(folder, exist_ok=True)
        resized(src, round(48 * factor)).save(
            os.path.join(folder, "ic_launcher.png"), optimize=True)

        canvas_edge = round(108 * factor)
        inner = round(canvas_edge * ADAPTIVE_SCALE)
        fg = Image.new("RGBA", (canvas_edge, canvas_edge), (0, 0, 0, 0))
        off = (canvas_edge - inner) // 2
        fg.alpha_composite(resized(square, inner), (off, off))
        fg.save(os.path.join(folder, "ic_launcher_foreground.png"),
                optimize=True)

    with open(os.path.join(IOS_SET, "Contents.json"), encoding="utf-8") as f:
        contents = json.load(f)
    for image in contents["images"]:
        points = float(image["size"].split("x")[0])
        scale = int(image["scale"].rstrip("x"))
        edge = round(points * scale)
        save_rgb(resized(square, edge),
                 os.path.join(IOS_SET, image["filename"]))

    os.makedirs(STORE, exist_ok=True)
    resized(square, 512).save(os.path.join(STORE, "play-icon-512.png"),
                              optimize=True)
    save_rgb(square, os.path.join(STORE, "app-store-icon-1024.png"))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
