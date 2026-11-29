#!/usr/bin/env python3
"""Makes the Mac app icon from the iPad one.

An iPad icon fills its whole square and the system rounds the corners. A Mac icon carries its
own shape: a rounded square inset from the edges, with a soft shadow under it. This reads
Parchment/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png (drawn by Tools/make_icon.swift)
and writes the ten sizes macOS asks for beside it.

    python3 Tools/make_mac_icons.py        (needs Pillow: pip install pillow)
"""
import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ICONSET = os.path.join(os.path.dirname(__file__), "..", "Parchment", "Assets.xcassets", "AppIcon.appiconset")
CANVAS = 1024   # the size the Mac icon is designed at
BODY = 824      # the rounded square inside it, as in Apple's icon template
SMOOTH = 4      # drawn this many times larger, then scaled down, for clean edges


def rounded_square_mask(size, body):
    """A square with continuously curved corners (a superellipse), centered in `size`."""
    mask = Image.new("L", (size, size), 0)
    half, center, power = body / 2, size / 2, 5.0
    points = []
    for step in range(720):
        angle = 2 * math.pi * step / 720
        cos, sin = math.cos(angle), math.sin(angle)
        x = center + half * math.copysign(abs(cos) ** (2 / power), cos)
        y = center + half * math.copysign(abs(sin) ** (2 / power), sin)
        points.append((x, y))
    ImageDraw.Draw(mask).polygon(points, fill=255)
    return mask


def mac_icon(source):
    big = CANVAS * SMOOTH
    art = source.convert("RGBA").resize((BODY * SMOOTH, BODY * SMOOTH), Image.LANCZOS)
    mask = rounded_square_mask(big, BODY * SMOOTH)

    body = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    inset = (big - BODY * SMOOTH) // 2
    body.paste(art, (inset, inset))
    body.putalpha(mask)

    # The shadow: the same shape in black, a little lower, blurred.
    shadow_alpha = ImageChops.offset(mask, 0, 10 * SMOOTH).filter(ImageFilter.GaussianBlur(10 * SMOOTH))
    shadow = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    shadow.putalpha(shadow_alpha.point(lambda value: int(value * 0.3)))

    return Image.alpha_composite(shadow, body).resize((CANVAS, CANVAS), Image.LANCZOS)


def main():
    icon = mac_icon(Image.open(os.path.join(ICONSET, "AppIcon-1024.png")))
    for pixels in (16, 32, 64, 128, 256, 512, 1024):
        icon.resize((pixels, pixels), Image.LANCZOS).save(os.path.join(ICONSET, f"AppIcon-mac-{pixels}.png"), optimize=True)
    print("Wrote the Mac icon sizes into", os.path.normpath(ICONSET))


if __name__ == "__main__":
    main()
