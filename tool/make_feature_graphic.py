"""Generates the Google Play feature graphic (1024x500, 24-bit PNG, no alpha).

Usage (from the repository root, with Pillow installed and Flutter on PATH):

    python tool/make_feature_graphic.py

Draws the app icon (store/app-store-icon-1024.png), "ST Reborn" and the
store subtitle of each language (store/texts/) on a calm background in the
icon's colours, into build/store-media/android/<lang>/images/, where
make_screenshots.py lays out the other store pictures.

The text is set in Roboto from the Flutter SDK (bin/cache/artifacts/
material_fonts), the font the app's own screenshots use, or in the PC's font
for Japanese and Chinese. Pillow cannot join Arabic letters, so the Arabic
graphic has no tagline. No trademark of
Bose goes onto the graphic.
"""

import json
import os
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON = os.path.join(ROOT, "store", "app-store-icon-1024.png")
OUT = os.path.join(ROOT, "build", "store-media")

W, H = 1024, 500

# The icon's colours (sampled from the source): navy ground, light grey
# dots, red pulse. The red is lifted a little for text on navy.
NAVY = (27, 38, 54)
NAVY_LIGHT = (40, 56, 80)
WHITE = (238, 242, 247)
MUTED = (184, 196, 214)
RED_TEXT = (236, 72, 60)

SCRIPT_FONTS = {
    "japanese": "C:/Windows/Fonts/YuGothM.ttc",
    "simplified": "C:/Windows/Fonts/msyh.ttc",
    "traditional": "C:/Windows/Fonts/msjh.ttc",
}


def flutter_fonts():
    root = os.environ.get("FLUTTER_ROOT")
    if not root:
        exe = shutil.which("flutter")
        if not exe:
            sys.exit("flutter not on PATH; set FLUTTER_ROOT")
        root = os.path.dirname(os.path.dirname(os.path.realpath(exe)))
    path = os.path.join(root, "bin", "cache", "artifacts", "material_fonts")
    if not os.path.isdir(path):
        # The SDK downloads its artifacts on first use.
        subprocess.run(["flutter", "precache"], check=False, shell=os.name == "nt")
    return path


def background():
    """A soft diagonal gradient from the icon's navy to a lighter navy."""
    img = Image.new("RGB", (W, H), NAVY)
    px = img.load()
    for y in range(H):
        for x in range(W):
            t = min(1.0, max(0.0, (x / W) * 0.7 + (1 - y / H) * 0.3))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(NAVY, NAVY_LIGHT))
    return img


def rounded_icon(edge):
    icon = Image.open(ICON).convert("RGB").resize((edge, edge), Image.LANCZOS)
    mask = Image.new("L", (edge * 4, edge * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, edge * 4 - 1, edge * 4 - 1], radius=round(edge * 4 * 0.22), fill=255)
    mask = mask.resize((edge, edge), Image.LANCZOS)
    return icon, mask


def make(lang, tagline, font, fonts, dest):
    img = background()
    edge = 280
    gap = 56
    icon, mask = rounded_icon(edge)
    bold = ImageFont.truetype(os.path.join(fonts, "roboto-bold.ttf"), 100)
    regular = ImageFont.truetype(
        SCRIPT_FONTS.get(font) or os.path.join(fonts, "roboto-regular.ttf"), 34)
    measure = ImageDraw.Draw(img)
    text_w = max(measure.textlength("ST Reborn", font=bold),
                 4 + measure.textlength(tagline, font=regular))
    # Icon and text as one group, centred; Play crops nothing of a feature
    # graphic, but some surfaces lay a play button or gradient over the edges.
    group = edge + gap + text_w
    if group > W - 2 * 56:
        sys.exit("%s: tagline too long for the graphic" % lang)
    ix, iy = round((W - group) / 2), (H - edge) // 2

    # A soft shadow under the icon.
    shadow = Image.new("L", (W, H), 0)
    shadow.paste(mask, (ix, iy + 10))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    img.paste(Image.new("RGB", (W, H), (10, 15, 24)), (0, 0),
              shadow.point(lambda v: v * 0.6))
    img.paste(icon, (ix, iy), mask)

    d = ImageDraw.Draw(img)
    tx = ix + edge + gap
    title_y = 160 if tagline else 190
    d.text((tx, title_y), "ST ", font=bold, fill=WHITE)
    d.text((tx + d.textlength("ST ", font=bold), title_y), "Reborn",
           font=bold, fill=RED_TEXT)
    d.text((tx + 4, title_y + 128), tagline, font=regular, fill=MUTED)

    os.makedirs(dest, exist_ok=True)
    img.save(os.path.join(dest, "featureGraphic.png"), optimize=True)


def main(out=OUT):
    fonts = flutter_fonts()
    with open(os.path.join(ROOT, "store", "languages.json"), encoding="utf-8") as f:
        languages = json.load(f)
    for lang in languages:
        with open(os.path.join(ROOT, "store", "texts", lang["app"] + ".txt"),
                  encoding="utf-8") as f:
            tagline = f.read().split("[subtitle]\n")[1].split("\n")[0]
        if lang["font"] == "arabic":
            tagline = ""
        make(lang["play"], tagline, lang["font"], fonts,
             os.path.join(out, "android", lang["play"], "images"))
    print("wrote %d feature graphics" % len(languages))


if __name__ == "__main__":
    main()
