#!/usr/bin/env python3
"""How much of a simulator's screenshot is black, 0 to 1 (release-gate.sh's ready_simulator).

    screen-dark.py <screenshot.bmp>

A screen still showing the start-up logo, or nothing yet, reads 0.98 or more; the Home Screen reads 0.00
(2026-12-13, iPad Air 13-inch, iOS 26.5). Exits 1, printing nothing, when the file isn't a picture it can read.
"""
import struct
import sys


def dark(data: bytes) -> float:
    if data[:2] != b"BM":
        raise ValueError("not a BMP")
    start, = struct.unpack_from("<I", data, 10)
    width, height = struct.unpack_from("<ii", data, 18)
    size = struct.unpack_from("<H", data, 28)[0] // 8
    height = abs(height)
    if width <= 0 or height == 0 or size not in (3, 4):
        raise ValueError("not a 24 or 32 bit picture")
    row = (width * size + 3) // 4 * 4
    points = [start + y * row + x * size for y in range(0, height, max(1, height // 64)) for x in range(0, width, max(1, width // 48))]
    if points[-1] + 3 > len(data):
        raise ValueError("cut short")
    return sum(sum(data[p:p + 3]) < 48 for p in points) / len(points)


if __name__ == "__main__":
    try:
        with open(sys.argv[1], "rb") as file:
            print(f"{dark(file.read()):.2f}")
    except (OSError, ValueError, IndexError, struct.error):
        sys.exit(1)
