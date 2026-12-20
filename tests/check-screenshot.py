#!/usr/bin/env python3
"""Colour assertions on QEMU screenshots (PPM or PNG).

Usage:
  check-screenshot.py IMG --desktop    teal #008080 >= 30 % of all pixels, the
                                       bottom 28 rows >= 50 % grey #C0C0C0 (+-8),
                                       icons: >= 3 % non-teal pixels in x < 100, y < 400,
                                       Start: >= 20 dark pixels (every channel <= 0x60)
                                       in x < 60 of the bottom 28 rows
  check-screenshot.py IMG --shutdown   >= 90 % black and >= 200 pixels within
                                       +-16 of orange #FF8000
  check-screenshot.py IMG --titlebar   some row y < 200 has a run of >= 100 contiguous
                                       blue-ish pixels (B >= 0x60, B >= max(R,G) + 0x30)
                                       that starts within +-32 of #000080, ends within
                                       +-32 of #1084D0 and never falls more than 8 in any
                                       channel below its running max (a gradient, not a
                                       flat bar or a tiled one that restarts)
  check-screenshot.py --selftest       checks the checks on synthetic images

Prints the measured values; exits 0 when the assertion holds, 1 otherwise.
"""
import os
import sys
import tempfile

from PIL import Image, ImageDraw

TEAL = (0x00, 0x80, 0x80)
GREY = (0xC0, 0xC0, 0xC0)
ORANGE = (0xFF, 0x80, 0x00)
BLACK = (0x00, 0x00, 0x00)
TITLE_NAVY = (0x00, 0x00, 0x80)
TITLE_BLUE = (0x10, 0x84, 0xD0)

TEAL_TOL = 8
GREY_TOL = 8
ORANGE_TOL = 16
BLACK_TOL = 16

TEAL_MIN = 0.30
TASKBAR_ROWS = 28
TASKBAR_GREY_MIN = 0.50
ICON_BOX = (100, 400)          # left icon column: x < 100, y < 400
ICON_NONTEAL_MIN = 0.03
START_WIDTH = 60               # Start button area: x < 60 within the taskbar rows
START_DARK_MAX = 0x60
START_DARK_MIN_PIXELS = 20
BLACK_MIN = 0.90
ORANGE_MIN_PIXELS = 200
TITLEBAR_BAND = 200            # the title bar must lie in rows y < 200
TITLEBAR_MIN_RUN = 100         # contiguous blue-ish pixels in one row
TITLEBAR_BLUE_MIN = 0x60       # blue-ish: B >= 0x60 and B >= max(R, G) + 0x30
TITLEBAR_BLUE_LEAD = 0x30
TITLEBAR_END_TOL = 32          # run ends within +-32 per channel of #000080 / #1084D0
TITLEBAR_SLACK = 8             # no channel may fall more than 8 below its running max


def _near(colour, target, tol):
    return all(abs(c - t) <= tol for c, t in zip(colour, target))


def _count(img, target, tol):
    """Number of pixels of IMG within TOL (per channel) of TARGET."""
    total = 0
    for count, colour in img.getcolors(maxcolors=img.width * img.height):
        if _near(colour, target, tol):
            total += count
    return total


def _count_dark(img, limit):
    """Number of pixels of IMG whose every channel is <= LIMIT."""
    return sum(count for count, colour in img.getcolors(maxcolors=img.width * img.height)
               if max(colour) <= limit)


def desktop_ok(img):
    """Return (ok, message) for the Win98 desktop assertion."""
    img = img.convert("RGB")
    pixels = img.width * img.height
    teal = _count(img, TEAL, TEAL_TOL) / pixels
    rows = min(TASKBAR_ROWS, img.height)
    bar = img.crop((0, img.height - rows, img.width, img.height))
    grey = _count(bar, GREY, GREY_TOL) / (bar.width * bar.height)
    icons = img.crop((0, 0, min(ICON_BOX[0], img.width), min(ICON_BOX[1], img.height)))
    nonteal = 1 - _count(icons, TEAL, TEAL_TOL) / (icons.width * icons.height)
    start = bar.crop((0, 0, min(START_WIDTH, bar.width), bar.height))
    dark = _count_dark(start, START_DARK_MAX)
    ok = (teal >= TEAL_MIN and grey >= TASKBAR_GREY_MIN
          and nonteal >= ICON_NONTEAL_MIN and dark >= START_DARK_MIN_PIXELS)
    msg = ("desktop: %dx%d teal=%.1f%% (min %.0f%%) taskbar-grey=%.1f%% (min %.0f%%) "
           "icon-column-nonteal=%.1f%% (min %.0f%%) start-dark=%d px (min %d)") % (
        img.width, img.height, teal * 100, TEAL_MIN * 100, grey * 100, TASKBAR_GREY_MIN * 100,
        nonteal * 100, ICON_NONTEAL_MIN * 100, dark, START_DARK_MIN_PIXELS)
    return ok, msg


def shutdown_ok(img):
    """Return (ok, message) for the shutdown-screen assertion."""
    img = img.convert("RGB")
    pixels = img.width * img.height
    black = _count(img, BLACK, BLACK_TOL) / pixels
    orange = _count(img, ORANGE, ORANGE_TOL)
    ok = black >= BLACK_MIN and orange >= ORANGE_MIN_PIXELS
    msg = "shutdown: %dx%d black=%.1f%% (min %.0f%%) orange=%d px (min %d)" % (
        img.width, img.height, black * 100, BLACK_MIN * 100, orange, ORANGE_MIN_PIXELS)
    return ok, msg


def _blueish(colour):
    r, g, b = colour
    return b >= TITLEBAR_BLUE_MIN and b >= max(r, g) + TITLEBAR_BLUE_LEAD


def _rising(run):
    """True when no channel of RUN falls more than TITLEBAR_SLACK below its running max."""
    top = [0, 0, 0]
    for colour in run:
        for i, c in enumerate(colour):
            if c < top[i] - TITLEBAR_SLACK:
                return False
            top[i] = max(top[i], c)
    return True


def titlebar_ok(img):
    """Return (ok, message) for the active Win98 title gradient assertion.

    Some row y < TITLEBAR_BAND must hold a run of >= TITLEBAR_MIN_RUN contiguous
    blue-ish pixels that starts near #000080, ends near #1084D0 and rises
    steadily in between (a flat bar or a restarting tiled gradient fails)."""
    img = img.convert("RGB")
    px = img.load()
    best = None  # (length, y, x0, x1) of the longest blue-ish run seen
    for y in range(min(TITLEBAR_BAND, img.height)):
        x = 0
        while x < img.width:
            if not _blueish(px[x, y]):
                x += 1
                continue
            x0 = x
            while x < img.width and _blueish(px[x, y]):
                x += 1
            run = [px[i, y] for i in range(x0, x)]
            if best is None or len(run) > best[0]:
                best = (len(run), y, x0, x - 1)
            if (len(run) >= TITLEBAR_MIN_RUN
                    and _near(run[0], TITLE_NAVY, TITLEBAR_END_TOL)
                    and _near(run[-1], TITLE_BLUE, TITLEBAR_END_TOL)
                    and _rising(run)):
                return True, ("titlebar: %dx%d gradient row y=%d x=%d..%d (%d px, min %d) "
                              "#%02X%02X%02X -> #%02X%02X%02X") % (
                    img.width, img.height, y, x0, x - 1, len(run), TITLEBAR_MIN_RUN,
                    *run[0], *run[-1])
    if best is None:
        return False, "titlebar: %dx%d no blue-ish pixel in y < %d" % (img.width, img.height, TITLEBAR_BAND)
    length, y, x0, x1 = best
    a, b = px[x0, y], px[x1, y]
    return False, ("titlebar: %dx%d no #000080 -> #1084D0 gradient run in y < %d; longest blue-ish "
                   "run y=%d x=%d..%d (%d px) #%02X%02X%02X -> #%02X%02X%02X rising=%s") % (
        img.width, img.height, TITLEBAR_BAND, y, x0, x1, length, *a, *b,
        _rising([px[i, y] for i in range(x0, x1 + 1)]))


CHECKS = {"--desktop": desktop_ok, "--shutdown": shutdown_ok, "--titlebar": titlebar_ok}


def check_file(path, mode):
    with Image.open(path) as img:
        ok, msg = CHECKS[mode](img)
    print("%s %s: %s" % ("PASS" if ok else "FAIL", path, msg))
    return ok


def selftest():
    w, h = 1024, 768

    def teal_desktop(icons, start):
        img = Image.new("RGB", (w, h), TEAL)
        draw = ImageDraw.Draw(img)
        draw.rectangle((0, h - 28, w - 1, h - 1), fill=GREY)
        if icons:  # five 32x32 icons with labels in the left column
            for i in range(5):
                y = 10 + i * 75
                draw.rectangle((30, y, 61, y + 31), fill=(255, 255, 0))
                draw.rectangle((15, y + 40, 80, y + 50), fill=(255, 255, 255))
        if start:  # dark "98" badge and "Start" text
            draw.rectangle((4, h - 22, 14, h - 8), fill=(0, 0, 0x50))
            draw.rectangle((20, h - 18, 50, h - 12), fill=(0, 0, 0))
        return img

    desktop = teal_desktop(True, True)
    no_icons = teal_desktop(False, True)
    no_start = teal_desktop(True, False)
    shutdown = Image.new("RGB", (w, h), BLACK)
    ImageDraw.Draw(shutdown).rectangle((300, 600, 700, 630), fill=ORANGE)
    white = Image.new("RGB", (w, h), (255, 255, 255))

    def window(bar):
        """Desktop with a 600 px wide window whose 18 px title bar starts at y=60.

        BAR(x, width) gives the title colour at x; the bar carries an app icon
        on the left, white title text in its middle rows and three grey buttons
        on the right, like an xfwm4 Chicago95 frame."""
        img = teal_desktop(True, True)
        draw = ImageDraw.Draw(img)
        x0, y0, bw, bh = 200, 60, 600, 18
        draw.rectangle((x0 - 4, y0 - 4, x0 + bw + 3, y0 + 300), fill=GREY)
        for x in range(bw):
            draw.line((x0 + x, y0, x0 + x, y0 + bh - 1), fill=bar(x, bw))
        draw.rectangle((x0 + 1, y0 + 1, x0 + 16, y0 + 16), fill=(255, 255, 0))
        draw.rectangle((x0 + 22, y0 + 5, x0 + 140, y0 + 12), fill=(255, 255, 255))
        draw.rectangle((x0 + bw - 52, y0 + 2, x0 + bw - 3, y0 + 15), fill=GREY)
        return img

    def lerp(a, b, t):
        return tuple(round(p + (q - p) * t) for p, q in zip(a, b))

    def banded(start, end):  # 64 bands stretched over the width, as xfwm4 draws title-*-stretch
        return lambda x, bw: lerp(start, end, (x * 64 // bw) / 63)

    gradient = window(banded(TITLE_NAVY, TITLE_BLUE))
    flat_blue = window(lambda x, bw: TITLE_NAVY)
    flat_light = window(lambda x, bw: TITLE_BLUE)
    grey_window = window(banded((0x80, 0x80, 0x80), (0xB5, 0xB5, 0xB5)))
    # the 256 px title-3 piece tiled instead of stretched: the gradient restarts
    sawtooth = window(lambda x, bw: lerp(TITLE_NAVY, TITLE_BLUE, ((x % 256) // 4) / 63))
    low = Image.new("RGB", (w, h), TEAL)
    low.paste(gradient.crop((0, 0, w, 100)), (0, TITLEBAR_BAND))
    expect = [
        ("desktop", desktop, "--desktop", True),
        ("no-icons", no_icons, "--desktop", False),
        ("no-start", no_start, "--desktop", False),
        ("desktop", desktop, "--shutdown", False),
        ("shutdown", shutdown, "--shutdown", True),
        ("shutdown", shutdown, "--desktop", False),
        ("white", white, "--desktop", False),
        ("white", white, "--shutdown", False),
        ("gradient", gradient, "--titlebar", True),
        ("flat-blue", flat_blue, "--titlebar", False),
        ("flat-light", flat_light, "--titlebar", False),
        ("grey-window", grey_window, "--titlebar", False),
        ("sawtooth", sawtooth, "--titlebar", False),
        ("below-band", low, "--titlebar", False),
        ("desktop", desktop, "--titlebar", False),
    ]
    failures = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, img, mode, want in expect:
            # Exercise both formats the boot test produces.
            for ext, fmt in ((".ppm", "PPM"), (".png", "PNG")):
                path = os.path.join(tmp, name + ext)
                img.save(path, fmt)
                got = check_file(path, mode)
                if got != want:
                    failures += 1
                    print("selftest: %s %s expected %s, got %s" % (name + ext, mode, want, got))
        # The command line must map the result to the exit code.
        path = os.path.join(tmp, "white.png")
        if main([path, "--desktop"]) != 1 or main([os.path.join(tmp, "desktop.png"), "--desktop"]) != 0:
            failures += 1
            print("selftest: exit codes wrong")
    print("selftest: %s" % ("OK" if failures == 0 else "%d FAILURE(S)" % failures))
    return 0 if failures == 0 else 1


def main(argv):
    if argv == ["--selftest"]:
        return selftest()
    if len(argv) != 2 or argv[1] not in CHECKS:
        print(__doc__, file=sys.stderr)
        return 2
    return 0 if check_file(argv[0], argv[1]) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
