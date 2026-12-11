#!/usr/bin/env python3
"""
Render a real terminal session to a PNG, for the screenshots in the README.

The command is executed here and its actual output is captured - nothing in the
image is typed in by hand. Used to produce docs/screenshots/*.png:

    python3 scripts/capture_session.py \
        --command "psql -d portops -f db/analytics/03_top_consignees_concentration.sql" \
        --out docs/screenshots/03_top_consignees.png \
        --title "Q03 - top ten consignees by TEU, H1 2026"

Requires Pillow. The database commands need psql on PATH.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import textwrap
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    "/usr/share/fonts/truetype/liberation2/LiberationMono-Regular.ttf",
    "/usr/share/fonts/truetype/ubuntu/UbuntuMono-R.ttf",
]

BG = (24, 26, 31)
BAR = (38, 41, 48)
FG = (214, 219, 226)
DIM = (138, 148, 162)
ACCENT = (126, 196, 143)


def load_font(size: int) -> ImageFont.FreeTypeFont:
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--command", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--title", default="")
    ap.add_argument("--cwd", default=".")
    ap.add_argument("--max-lines", type=int, default=40)
    ap.add_argument("--font-size", type=int, default=15)
    args = ap.parse_args()

    proc = subprocess.run(
        args.command, shell=True, cwd=args.cwd,
        capture_output=True, text=True, env={**os.environ, "PSQL_PAGER": "cat"},
    )
    output = (proc.stdout + proc.stderr).rstrip("\n").splitlines()
    if len(output) > args.max_lines:
        output = output[: args.max_lines] + ["... (output truncated for the screenshot)"]

    font = load_font(args.font_size)
    small = load_font(max(args.font_size - 3, 10))
    char_w = font.getbbox("M")[2]
    line_h = args.font_size + 5

    wrapped = []
    for line in output:
        # terminal wrapping, so nothing runs off the right edge
        if len(line) * char_w > 1500:
            wrapped.extend(textwrap.wrap(line, width=1500 // char_w, subsequent_indent="  "))
        else:
            wrapped.append(line)

    title_h = 34 if args.title else 0
    prompt_h = line_h + 8
    pad = 18
    width = min(1560, max(760, max((len(l) for l in wrapped), default=60) * char_w + pad * 2))
    height = title_h + prompt_h + len(wrapped) * line_h + pad * 2

    img = Image.new("RGB", (width, height), BG)
    draw = ImageDraw.Draw(img)

    if args.title:
        draw.rectangle([0, 0, width, title_h], fill=BAR)
        for i, colour in enumerate([(237, 106, 94), (245, 191, 79), (98, 197, 84)]):
            cx = 16 + i * 20
            draw.ellipse([cx, title_h // 2 - 5, cx + 10, title_h // 2 + 5], fill=colour)
        draw.text((80, 9), args.title, font=small, fill=DIM)

    y = title_h + pad // 2
    draw.text((pad, y), "$ ", font=font, fill=ACCENT)
    draw.text((pad + 2 * char_w, y), args.command, font=font, fill=FG)
    y += prompt_h

    for line in wrapped:
        draw.text((pad, y), line, font=font, fill=FG if not line.startswith("...") else DIM)
        y += line_h

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(out)
    print(f"wrote {out} ({img.width}x{img.height}, {len(wrapped)} lines of real output)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
