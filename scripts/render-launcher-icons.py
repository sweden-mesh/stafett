#!/usr/bin/env python3
"""Draws the launcher icon's PNG files from its vector drawables.

Android 8 and newer use the vector files (mipmap-anydpi-v26). Android 7 has no adaptive icons and
takes mipmap-<density>/ic_launcher.png, which this script draws from the same paths, so the two
cannot drift apart. Run it after changing a drawable:

    python3 scripts/render-launcher-icons.py            writes the five PNG files
    python3 scripts/render-launcher-icons.py preview.png   also a sheet to look at

Only straight paths are understood (M, L, Z with absolute points), which is all the icon uses.
Needs Pillow.
"""
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

from PIL import Image, ImageDraw

RES = Path(__file__).resolve().parent.parent / "android/app/src/main/res"
NS = "{http://schemas.android.com/apk/res/android}"
SIZES = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
OVERSAMPLE = 8


def shapes(name):
    """The polygons of a drawable, as (colour, [points]) in the 108 viewport."""
    out = []
    for path in ET.parse(RES / "drawable" / f"{name}.xml").getroot().iter("path"):
        data = path.get(NS + "pathData")
        if re.search(r"[^MLZ0-9., -]", data):
            raise SystemExit(f"{name}: only M, L and Z are understood, got {data!r}")
        points = [(float(x), float(y)) for x, y in re.findall(r"(-?[\d.]+),(-?[\d.]+)", data)]
        out.append((path.get(NS + "fillColor"), points))
    return out


def draw(layers, px, crop, tint=None):
    """The layers drawn on top of each other, showing the middle `crop` of the 108 viewport."""
    big = px * OVERSAMPLE
    image = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    pen = ImageDraw.Draw(image)
    scale = big / crop
    offset = (108 - crop) / 2
    for layer in layers:
        for colour, points in shapes(layer):
            pen.polygon([((x - offset) * scale, (y - offset) * scale) for x, y in points], fill=tint or colour)
    return image.resize((px, px), Image.LANCZOS)


def legacy(px):
    """Android 7's icon: the launcher shows the PNG as it is, so it is the middle 72 of 108, square."""
    return draw(["ic_launcher_background", "ic_launcher_foreground"], px, 72)


def main():
    for density, px in SIZES.items():
        target = RES / f"mipmap-{density}" / "ic_launcher.png"
        legacy(px).save(target)
        print(target.relative_to(RES.parent.parent.parent.parent.parent), px)
    if len(sys.argv) > 1:
        # A sheet: the adaptive icon under a circle and a rounded square at 192 and 48, the
        # monochrome layer as a launcher would tint it, and the Android 7 icon.
        sheet = Image.new("RGB", (4 * 216 + 5 * 24, 216 + 2 * 24 + 72), "#808890")
        x = 24
        for mask_shape in ("circle", "squircle"):
            for px in (192, 48):
                icon = draw(["ic_launcher_background", "ic_launcher_foreground"], px, 72)
                mask = Image.new("L", (px * 4, px * 4), 0)
                pen = ImageDraw.Draw(mask)
                if mask_shape == "circle":
                    pen.ellipse([0, 0, px * 4 - 1, px * 4 - 1], fill=255)
                else:
                    pen.rounded_rectangle([0, 0, px * 4 - 1, px * 4 - 1], radius=px, fill=255)
                sheet.paste(icon, (x, 24), mask.resize((px, px), Image.LANCZOS))
                x += px + 24
        themed = Image.new("RGB", (192, 192), "#D7E3F0")
        mono = draw(["ic_launcher_monochrome"], 192, 72, tint="#1B2B3A")
        themed.paste(mono, (0, 0), mono)
        mask = Image.new("L", (768, 768), 0)
        ImageDraw.Draw(mask).ellipse([0, 0, 767, 767], fill=255)
        sheet.paste(themed, (x, 24), mask.resize((192, 192), Image.LANCZOS))
        x += 216
        sheet.paste(legacy(48), (24, 24 + 216))
        sheet.save(sys.argv[1])
        print(sys.argv[1])


if __name__ == "__main__":
    main()
