#!/usr/bin/env python3
"""Draw the 8x8 pixel-art sport balls (dark-header and light-header variants) as base64 PNG."""
import base64, io, sys, tempfile
from PIL import Image

PAL_DARK = {
    ".": None,
    "E": (255, 255, 255, 255),  # bright edge on dark headers
    "W": (255, 255, 255, 255),  # white fill
    "B": (150, 82, 36, 255),    # football brown
    "O": (255, 140, 30, 255),   # basketball orange
    "o": (70, 34, 10, 255),     # basketball seams
    "R": (214, 40, 40, 255),    # stitches
    "Y": (214, 232, 70, 255),   # softball yellow
}

PAL_LIGHT = {
    ".": None,
    "E": (20, 14, 10, 255),     # dark edge on light headers (e.g. gold/yellow)
    "W": (255, 255, 255, 255),  # white fill
    "B": (150, 82, 36, 255),
    "O": (240, 120, 16, 255),
    "o": (40, 20, 8, 255),
    "R": (200, 28, 28, 255),
    "Y": (224, 240, 80, 255),
}

ICONS = {
    "FOOTBALL": [
        "......EE",
        "...EEBBE",
        "..EBBEBE",
        ".EBEBBBE",
        "EBBBEBE.",
        "EBEBBE..",
        "EBBEE...",
        "EE......",
    ],
    "BASKETBALL": [
        "..EEEE..",
        ".EOoOOE.",
        "EOOoOOOE",
        "EooooooE",
        "EOOoOOOE",
        "EOOoOOOE",
        ".EOoOOE.",
        "..EEEE..",
    ],
    "BASEBALL": [
        "..EEEE..",
        ".EWRWWE.",
        "EWWWRWWE",
        "EWRWWWRW",
        "EWRWWWRW",
        "EWWWRWWE",
        ".EWRWWE.",
        "..EEEE..",
    ],
    "SOFTBALL": [
        "..EEEE..",
        ".EYRYYE.",
        "EYYYRYYE",
        "EYRYYYRE",
        "EYRYYYRE",
        "EYYYRYYE",
        ".EYRYYE.",
        "..EEEE..",
    ],
}

# Keep baseball right-edge symmetric ("E" on border)
ICONS["BASEBALL"] = [
    "..EEEE..",
    ".EWRRWE.",
    "EWWRWWWE",
    "EWRWWRWE",
    "EWRWWRWE",
    "EWWRWWWE",
    ".EWRRWE.",
    "..EEEE..",
]
ICONS["SOFTBALL"] = [
    "..EEEE..",
    ".EYRRYE.",
    "EYYRYYYE",
    "EYRYYRYE",
    "EYRYYRYE",
    "EYYRYYYE",
    ".EYRRYE.",
    "..EEEE..",
]

debug = "--debug" in sys.argv
debug_dir = tempfile.mkdtemp(prefix="csh_icons_") if debug else None

for suffix, pal in [("", PAL_DARK), ("_LIGHT", PAL_LIGHT)]:
    for name, rows in ICONS.items():
        im = Image.new("RGBA", (8, 8), (0, 0, 0, 0))
        for y, r in enumerate(rows):
            for x, c in enumerate(r):
                if pal[c]:
                    im.putpixel((x, y), pal[c])
        buf = io.BytesIO()
        im.save(buf, "PNG", optimize=True)
        if debug:
            big = im.resize((80, 80), Image.NEAREST)
            big.save("%s/icon_%s%s.png" % (debug_dir, name.lower(), suffix.lower()))
        print('%s%s_ICON = "%s"' % (name, suffix, base64.b64encode(buf.getvalue()).decode()))
