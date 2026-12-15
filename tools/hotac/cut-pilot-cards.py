#!/usr/bin/env python3
"""Cuts the HOTAC Imperial pilot cards out of "Imperial AI and Elite Pilot Cards v2.07.25.pdf"
(in xwing-hotac's hotac/ folder) into assets/HotAC/ImperialPilotCards/<pilot id>.jpg, one picture per
card of MissionData.lua's pilotDeck, plus back.jpg (the Empire Elite card back, at the same size).

    python3 tools/hotac/cut-pilot-cards.py "../xwing-hotac/hotac/Imperial AI and Elite Pilot Cards v2.07.25.pdf"

Needs pdftoppm (poppler) and Pillow. Pages 6-14 hold four cards each (page 13 three), lying on their
side. A pilot's id ends in -p<page>-<n>, n counted with the cards turned upright (the page turned a
quarter clockwise): the page's top-left card is n = 2, top-right 4, bottom-left 1, bottom-right 3.
"""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(REPO, "TTS_xwing/src/Game/HotAC/Mission/MissionData.lua")
OUT = os.path.join(REPO, "assets/HotAC/ImperialPilotCards")
BACK = os.path.join(REPO, "assets/HotAC/Imperial Cardbacks/Empire-Elite-Back.png")
DPI = 144  # the PDF's pictures are 144 ppi
CARD = (794, 569)  # a card on its side, in pixels at DPI
# the page's quadrants (top-left, top-right, bottom-left, bottom-right) -> n in the pilot's id
QUADRANT_TO_N = {1: 2, 2: 4, 3: 1, 4: 3}


def pilot_ids():
    ids = {}
    with open(DATA, encoding="utf-8") as f:
        for m in re.finditer(r'id = "([^"]+-p(\d+)-(\d))"', f.read()):
            ids[(int(m[2]), int(m[3]))] = m[1]
    return ids


def cut(page_png):
    """The cards on a page, upright, by quadrant (1-4), leaving out an empty one."""
    im = Image.open(page_png).convert("RGB")
    grey = np.asarray(im.convert("L")).astype(int)
    h, w = grey.shape
    dark = grey < 200
    # split at the gutters: the lightest column and row near the middle
    cx = w // 2 - 60 + int(np.argmin(dark[:, w // 2 - 60:w // 2 + 60].mean(axis=0)))
    cy = h // 2 - 60 + int(np.argmin(dark[h // 2 - 60:h // 2 + 60, :].mean(axis=1)))
    cards = {}
    for q, (x0, y0, x1, y1) in enumerate([(0, 0, cx, cy), (cx, 0, w, cy), (0, cy, cx, h), (cx, cy, w, h)], 1):
        ink = grey[y0:y1, x0:x1] < 235
        if ink.mean() < 0.2:
            continue
        ys = np.where(ink.mean(axis=1) > 0.3)[0]
        xs = np.where(ink.mean(axis=0) > 0.3)[0]
        # each card is the same size: measured from its outer edges (the gutter side can catch a neighbour)
        left = x0 + xs[0] if q in (1, 3) else x0 + xs[-1] + 1 - CARD[0]
        top = y0 + ys[0] if q in (1, 2) else y0 + ys[-1] + 1 - CARD[1]
        card = im.crop((left, top, left + CARD[0], top + CARD[1]))
        cards[q] = card.transpose(Image.ROTATE_270)  # a quarter clockwise: upright
    return cards


def main(pdf):
    ids = pilot_ids()
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["pdftoppm", "-r", str(DPI), "-f", "6", "-l", "14", "-png", pdf, os.path.join(tmp, "p")], check=True)
        for name in sorted(os.listdir(tmp)):
            page = int(re.search(r"(\d+)\.png$", name)[1])
            for q, card in cut(os.path.join(tmp, name)).items():
                pilot = ids.pop((page, QUADRANT_TO_N[q]))
                card.save(os.path.join(OUT, pilot + ".jpg"), quality=90, optimize=True)
    if ids:
        sys.exit("no card found for " + ", ".join(sorted(ids.values())))
    size = (CARD[1], CARD[0])
    Image.open(BACK).convert("RGB").resize(size, Image.LANCZOS).save(os.path.join(OUT, "back.jpg"), quality=90, optimize=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
