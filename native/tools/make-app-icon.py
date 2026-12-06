#!/usr/bin/env python3
"""Make the app icon (WordsOfLife/Assets.xcassets/AppIcon.appiconset) from one square picture.

    python3 native/tools/make-app-icon.py [source]     (default: native/tools/app-icon-source.webp; needs Pillow)

iPhone and iPad get the picture whole, 1024 px and opaque: iOS cuts its own rounded corners.
The Mac gets it inside the macOS squircle of Apple's 1024 grid (824 px, inset 100, continuous
corners of radius 185.4), transparent outside and with no baked shadow: macOS 26 sets an icon
whose pixels stray past that shape on a grey tile, smaller (decision 83, docs/native-plan.md).
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

NATIVE = Path(__file__).resolve().parent.parent
SOURCE = Path(__file__).resolve().parent / "app-icon-source.webp"
ICONSET = NATIVE / "WordsOfLife" / "Assets.xcassets" / "AppIcon.appiconset"

# The Mac sizes in points, each at 1x and 2x.
MAC_POINTS = [16, 32, 128, 256, 512]
GRID, BODY, RADIUS = 1024, 824, 185.4
# A pixel inside Apple's outline all round, so no edge pixel strays past macOS 26's mask.
INSET = 1
SUPERSAMPLE = 4


def cubic(p0, p1, p2, p3, steps=48):
    for i in range(1, steps + 1):
        t = i / steps
        u = 1 - t
        yield (u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
               u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1])


def squircle(left, top, size, r):
    """The outline of a rounded square with Apple's continuous corners, clockwise from the top
    edge: each corner is three cubic curves running 1.528 r along both edges (the iOS 7 shape)."""
    right, bottom = left + size, top + size
    # One corner, as (along the first edge, in from it) offsets from the corner, in units of r.
    corner = [((1.52866483, 0), (1.08849323, 0), (0.86840689, 0), (0.63149399, 0.07491100)),
              ((0.63149399, 0.07491100), (0.37282392, 0.16905955), (0.16905955, 0.37282392), (0.07491100, 0.63149399)),
              ((0.07491100, 0.63149399), (0, 0.86840689), (0, 1.08849323), (0, 1.52866483))]
    # Each corner's point, and the directions "along" (back up the edge drawn so far) and "in".
    corners = [((right, top), (-1, 0), (0, 1)), ((right, bottom), (0, -1), (-1, 0)),
               ((left, bottom), (1, 0), (0, -1)), ((left, top), (0, 1), (1, 0))]
    points = []
    for (cx, cy), along, inward in corners:
        def at(p):
            a, b = p
            return (cx + r * (a * along[0] + b * inward[0]), cy + r * (a * along[1] + b * inward[1]))
        points.append(at(corner[0][0]))
        for segment in corner:
            points.extend(cubic(*(at(p) for p in segment)))
    return points


def mac_master(art):
    """The 1024 px Mac icon: the picture in the squircle, transparent around it."""
    size = BODY - 2 * INSET
    big = GRID * SUPERSAMPLE
    mask = Image.new("L", (big, big), 0)
    origin = (GRID - size) / 2 * SUPERSAMPLE
    ImageDraw.Draw(mask).polygon(squircle(origin, origin, size * SUPERSAMPLE, RADIUS * SUPERSAMPLE), fill=255)
    mask = mask.resize((GRID, GRID), Image.LANCZOS)
    icon = Image.new("RGBA", (GRID, GRID), (0, 0, 0, 0))
    offset = (GRID - size) // 2
    icon.paste(art.resize((size, size), Image.LANCZOS), (offset, offset))
    icon.putalpha(mask)
    return icon


def scaled(master, pixels):
    image = master.resize((pixels, pixels), Image.LANCZOS)
    # The mosaic blurs into mud at the smallest sizes; a little sharpening keeps the cross crisp.
    # Its colours only: sharpening the edge's transparency would put pixels outside the squircle.
    if pixels <= 64:
        alpha = image.getchannel("A")
        image = image.convert("RGB").filter(ImageFilter.UnsharpMask(radius=1, percent=60, threshold=2))
        image.putalpha(alpha)
    return image


def main():
    source = Path(sys.argv[1]) if len(sys.argv) > 1 else SOURCE
    art = Image.open(source).convert("RGB")
    if art.width != art.height:
        sys.exit(f"{source} is {art.width}x{art.height}; the icon needs a square picture")
    ICONSET.mkdir(parents=True, exist_ok=True)
    for old in ICONSET.glob("*.png"):
        old.unlink()

    images = []
    art.resize((GRID, GRID), Image.LANCZOS).save(ICONSET / "ios-1024.png", optimize=True)
    images.append({"filename": "ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"})

    master = mac_master(art)
    for points in MAC_POINTS:
        for scale in (1, 2):
            pixels = points * scale
            # A file of its own for each slot, as Xcode names them.
            name = f"mac-{points}" + ("@2x" if scale == 2 else "") + ".png"
            scaled(master, pixels).save(ICONSET / name, optimize=True)
            images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{points}x{points}"})

    info = {"author": "xcode", "version": 1}
    (ICONSET / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2) + "\n")
    (ICONSET.parent / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")
    print(f"Wrote {len(images)} icon entries to {ICONSET.relative_to(NATIVE.parent)}")


if __name__ == "__main__":
    main()
