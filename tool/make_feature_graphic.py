"""Generates the Google Play feature graphic (1024x500, 24-bit PNG, no alpha).

Usage (from the repository root, with Pillow installed and Flutter on PATH):

    python tool/make_feature_graphic.py

Draws the app icon (store/app-store-icon-1024.png), "ST Reborn" and a short
tagline per language on a calm background in the icon's colours. Writes

  * store/feature-graphic-<lang>.png for en-US and de-DE,
  * fastlane/metadata/android/<lang>/images/featureGraphic.png (where
    fastlane supply looks for it).

The text is set in Roboto from the Flutter SDK (bin/cache/artifacts/
material_fonts), the font the app's own screenshots use. No trademark of
Bose goes onto the graphic.
"""

import os
import shutil
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICON = os.path.join(ROOT, "store", "app-store-icon-1024.png")
STORE = os.path.join(ROOT, "store")
FASTLANE = os.path.join(ROOT, "fastlane", "metadata", "android")

W, H = 1024, 500

# The icon's colours (sampled from the source): navy ground, light grey
# dots, red pulse. The red is lifted a little for text on navy.
NAVY = (27, 38, 54)
NAVY_LIGHT = (40, 56, 80)
WHITE = (238, 242, 247)
MUTED = (184, 196, 214)
RED_TEXT = (236, 72, 60)

# Short, no trademarks; the stores' subtitle texts say the same.
TAGLINES = {
    "en-US": "Remote for your STR speakers",
    "de-DE": "Deine STR-Lautsprecher steuern",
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


def make(lang, fonts):
    img = background()
    edge = 280
    gap = 56
    icon, mask = rounded_icon(edge)
    bold = ImageFont.truetype(os.path.join(fonts, "roboto-bold.ttf"), 100)
    regular = ImageFont.truetype(os.path.join(fonts, "roboto-regular.ttf"), 34)
    measure = ImageDraw.Draw(img)
    text_w = max(measure.textlength("ST Reborn", font=bold),
                 4 + measure.textlength(TAGLINES[lang], font=regular))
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
    title_y = 160
    d.text((tx, title_y), "ST ", font=bold, fill=WHITE)
    d.text((tx + d.textlength("ST ", font=bold), title_y), "Reborn",
           font=bold, fill=RED_TEXT)
    d.text((tx + 4, title_y + 128), TAGLINES[lang], font=regular, fill=MUTED)

    out = os.path.join(STORE, "feature-graphic-%s.png" % lang)
    img.save(out, optimize=True)
    dest = os.path.join(FASTLANE, lang, "images")
    os.makedirs(dest, exist_ok=True)
    shutil.copyfile(out, os.path.join(dest, "featureGraphic.png"))
    print("wrote", os.path.relpath(out, ROOT))


def main():
    fonts = flutter_fonts()
    for lang in TAGLINES:
        make(lang, fonts)


if __name__ == "__main__":
    main()
