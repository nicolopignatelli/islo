#!/usr/bin/env python3
"""Compares two directories of frames written by `islo --frames`, pixel by pixel.

    tools/compare_frames.py <before> <after> [--diff <dir>]

For every frame in both: the largest difference in any channel (0-255), and how
many pixels differ by more than 2 and by more than 8. With --diff, writes each
frame's differences, magnified 16 times, to that directory. Exits with 1 when a
frame is missing from either side.

Needs Pillow and numpy.
"""
import argparse
import sys
from pathlib import Path

import numpy as np
from PIL import Image


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--diff", type=Path)
    args = parser.parse_args()

    before = {p.name for p in args.before.glob("*.png")}
    after = {p.name for p in args.after.glob("*.png")}
    missing = sorted(before ^ after)
    for name in missing:
        print(f"only in {'before' if name in before else 'after'}: {name}")
    if args.diff:
        args.diff.mkdir(parents=True, exist_ok=True)

    print(f"{'frame':<34}{'max':>5}{'>2':>10}{'>8':>10}")
    for name in sorted(before & after):
        a = np.asarray(Image.open(args.before / name).convert("RGB"), dtype=np.int16)
        b = np.asarray(Image.open(args.after / name).convert("RGB"), dtype=np.int16)
        if a.shape != b.shape:
            print(f"{name:<34} sizes differ: {a.shape} and {b.shape}")
            continue
        difference = np.abs(a - b).max(axis=2)
        print(f"{name[:-4]:<34}{difference.max():>5}{(difference > 2).sum():>10}{(difference > 8).sum():>10}")
        if args.diff:
            image = np.clip(difference * 16, 0, 255).astype(np.uint8)
            Image.fromarray(image).save(args.diff / name)
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
