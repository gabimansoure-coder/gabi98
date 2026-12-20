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


def check_file(path, mode):
    with Image.open(path) as img:
        ok, msg = (desktop_ok if mode == "--desktop" else shutdown_ok)(img)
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
    expect = [
        ("desktop", desktop, "--desktop", True),
        ("no-icons", no_icons, "--desktop", False),
        ("no-start", no_start, "--desktop", False),
        ("desktop", desktop, "--shutdown", False),
        ("shutdown", shutdown, "--shutdown", True),
        ("shutdown", shutdown, "--desktop", False),
        ("white", white, "--desktop", False),
        ("white", white, "--shutdown", False),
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
    if len(argv) != 2 or argv[1] not in ("--desktop", "--shutdown"):
        print(__doc__, file=sys.stderr)
        return 2
    return 0 if check_file(argv[0], argv[1]) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
