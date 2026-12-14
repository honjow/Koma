"""Compare the exposed window rim with a clear area of the receding page.

Use original device frames where all four edges are exposed. Pick a blank
patch of the same surface, clear of status icons, text and the incoming page.
Requires Pillow. See docs/plans/active/continuous-motion.md.
"""
from argparse import ArgumentParser
from pathlib import Path

from PIL import Image, ImageStat


def main() -> int:
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("frames", nargs="+", type=Path)
    parser.add_argument("--inside", nargs=4, type=float, required=True, metavar=("X1", "Y1", "X2", "Y2"),
                        help="Interior sample rectangle as percentages of the recording")
    parser.add_argument("--max-delta", type=int, required=True, help="Allowed difference in luma (0–255)")
    args = parser.parse_args()
    x1, y1, x2, y2 = args.inside
    if not (0 <= x1 < x2 <= 100 and 0 <= y1 < y2 <= 100 and 0 <= args.max_delta < 255):
        parser.error("Invalid rectangle or tolerance")
    failed = False
    print("frame inside left right top bottom max_delta")
    for path in args.frames:
        with Image.open(path) as image:
            gray = image.convert("L")
        w, h = gray.size
        ref = (round(w*x1/100), round(h*y1/100), round(w*x2/100), round(h*y2/100))
        if ref[2] <= ref[0] or ref[3] <= ref[1]:
            parser.error(f"Empty sample on {path}")
        # Median rejects isolated status icons and compression noise. Keep
        # the strip narrow to avoid crossing into the scaled content.
        rim = max(1, round(min(w, h) / 300))
        regions = [ref, (0, 0, rim, h), (w-rim, 0, w, h), (0, 0, w, rim), (0, h-rim, w, h)]
        inside, *edges = [ImageStat.Stat(gray.crop(box)).median[0] for box in regions]
        delta = max(abs(edge - inside) for edge in edges)
        print(path.name, inside, *edges, delta)
        failed |= delta > args.max_delta
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
