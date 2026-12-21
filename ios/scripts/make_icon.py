"""Draws the app icon (a pink heart with a download arrow) into the asset catalog.

    python3 ios/scripts/make_icon.py      (needs Pillow: pip install pillow)
"""
import math
import pathlib

from PIL import Image, ImageDraw

OUT = pathlib.Path(__file__).resolve().parent.parent / "YouTubePyLoader/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
SIZE = 1024
SCALE = 4  # draw big, then scale down for smooth edges
PINK = (255, 183, 213)
DARK = (59, 15, 38)


def main():
    w = SIZE * SCALE
    img = Image.new("RGB", (w, w), (0, 0, 0))
    d = ImageDraw.Draw(img)

    # Heart
    cx, cy, r = w / 2, w * 0.48, w * 0.0215
    points = []
    for i in range(720):
        t = math.pi * 2 * i / 720
        x = 16 * math.sin(t) ** 3
        y = 13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t)
        points.append((cx + x * r, cy - y * r))
    d.polygon(points, fill=PINK)

    # Download arrow and the line under it
    aw, top, mid, tip = w * 0.07, w * 0.34, w * 0.47, w * 0.585
    d.rounded_rectangle([cx - aw / 2, top, cx + aw / 2, mid + w * 0.02], radius=aw / 2, fill=DARK)
    hw = w * 0.135
    d.polygon([(cx - hw, mid - w * 0.01), (cx + hw, mid - w * 0.01), (cx, tip)], fill=DARK)
    bh = aw * 0.75
    d.rounded_rectangle([cx - w * 0.11, w * 0.615, cx + w * 0.11, w * 0.615 + bh], radius=bh / 2, fill=DARK)

    # Sparkles
    def sparkle(x, y, s):
        d.polygon([(x, y - s), (x + s * 0.28, y - s * 0.28), (x + s, y), (x + s * 0.28, y + s * 0.28),
                   (x, y + s), (x - s * 0.28, y + s * 0.28), (x - s, y), (x - s * 0.28, y - s * 0.28)], fill=PINK)

    sparkle(w * 0.17, w * 0.19, w * 0.055)
    sparkle(w * 0.85, w * 0.79, w * 0.045)
    sparkle(w * 0.83, w * 0.16, w * 0.03)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    img.resize((SIZE, SIZE), Image.LANCZOS).save(OUT, optimize=True)
    print("icon saved:", OUT)


if __name__ == "__main__":
    main()
