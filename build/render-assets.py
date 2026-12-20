#!/usr/bin/env python3
"""Render Gabi98's original artwork and sounds (deterministic, CC0).

Usage: python3 build/render-assets.py OUTDIR

Writes the Plymouth images, Start button, Whisker banner, icons, xfwm4 title
XPMs and the Gabi98 sound theme under OUTDIR. Every file is drawn or
synthesized here; nothing is derived from Microsoft artwork. Needs Pillow;
sounds use only the standard library.
"""
import math
import random
import struct
import sys
import wave
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, features

NAVY = "#000080"
TITLE_BLUE = "#1084D0"
GREY = "#808080"
LIGHT_GREY = "#B5B5B5"
SKY = "#3A6EA5"
ORANGE = "#FF8000"
WHITE = "#FFFFFF"
BLACK = "#000000"

RATE = 44100

FONT_CANDIDATES = {
    "latin": ["/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
              "/System/Library/Fonts/Supplemental/Arial.ttf"],
    "arabic": ["/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf",
               "/System/Library/Fonts/Supplemental/GeezaPro.ttc",
               "/System/Library/Fonts/GeezaPro.ttc"],
}

# 3x5 pixel digits for the Start button badge.
PIXEL_DIGITS = {
    "9": ["111", "101", "111", "001", "111"],
    "8": ["111", "101", "111", "101", "111"],
}


# ---------------------------------------------------------------- helpers

def rgb(colour):
    return tuple(int(colour[i:i + 2], 16) for i in (1, 3, 5))


def lerp(a, b, t):
    ca, cb = rgb(a), rgb(b)
    return tuple(round(x + (y - x) * t) for x, y in zip(ca, cb))


def load_font(script, size):
    """The one place fonts are looked up: Noto in CI, macOS fonts locally, else Pillow's default."""
    for path in FONT_CANDIDATES[script]:
        if Path(path).is_file():
            return ImageFont.truetype(path, size)
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def arabic_layout(text):
    """Return (text, draw kwargs) so Arabic is shaped with whatever is available."""
    if features.check("raqm"):
        return text, {"direction": "rtl", "language": "ar"}
    try:
        import arabic_reshaper
        from bidi.algorithm import get_display
    except ImportError:
        return text, {}
    return get_display(arabic_reshaper.reshape(text)), {}


def draw_text_centred(draw, width, y, runs, size, fill):
    """Draw one line centred horizontally with crisp pixels.

    runs: [(text, script)] in visual left-to-right order, so Latin digits are
    drawn with the Latin font even when the Arabic font lacks them.
    """
    draw.fontmode = "1"
    pieces = []
    for text, script in runs:
        font = load_font(script, size)
        kwargs = {}
        if script == "arabic":
            text, kwargs = arabic_layout(text)
        left, _, right, _ = draw.textbbox((0, 0), text, font=font, **kwargs)
        pieces.append((text, font, kwargs, left, right - left))
    x = (width - sum(p[4] for p in pieces)) // 2
    for text, font, kwargs, left, w in pieces:
        draw.text((x - left, y), text, font=font, fill=fill, **kwargs)
        x += w


def save_png(img, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, "PNG")


def draw_cloud_badge(img, box, frame=2):
    """Sky-blue rounded rectangle, three white cloud clusters, white frame."""
    draw = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    radius = max(3, min(w, h) // 8)
    draw.rounded_rectangle(box, radius=radius, fill=SKY, outline=WHITE, width=frame)
    # each cloud: (centre x, centre y, scale) as fractions of the badge
    for cx, cy, s in ((0.30, 0.32, 0.20), (0.68, 0.50, 0.24), (0.36, 0.74, 0.17)):
        ux, uy = x0 + cx * w, y0 + cy * h
        r = s * min(w, h)
        for dx, dy, k in ((-0.8, 0.15, 0.55), (0.0, -0.15, 0.75), (0.8, 0.15, 0.55)):
            ex, ey, er = ux + dx * r, uy + dy * r, k * r
            draw.ellipse((round(ex - er * 1.3), round(ey - er), round(ex + er * 1.3), round(ey + er)), fill=WHITE)


def write_xpm(img, path, name):
    """Write an RGB image as XPM with one char per pixel and uppercase #RRGGBB colours."""
    chars = ".#+@$%&*=-;>,')!~{]^/(_:<[}|1234567890abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
    raw = img.convert("RGB").tobytes()
    pixels = [tuple(raw[i:i + 3]) for i in range(0, len(raw), 3)]
    colours = sorted(set(pixels))
    if len(colours) > len(chars):
        raise ValueError("%s: %d colours exceed one char per pixel" % (path, len(colours)))
    key = {c: chars[i] for i, c in enumerate(colours)}
    w, h = img.size
    lines = ["/* XPM */", "static char * %s[] = {" % name, '"%d %d %d 1",' % (w, h, len(colours))]
    lines += ['"%s c #%02X%02X%02X",' % ((key[c],) + c) for c in colours]
    rows = ['"%s"' % "".join(key[p] for p in pixels[y * w:(y + 1) * w]) for y in range(h)]
    lines.append(",\n".join(rows) + "};")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


def write_wav(path, left, right):
    path.parent.mkdir(parents=True, exist_ok=True)
    data = bytearray()
    for l, r in zip(left, right):
        data += struct.pack("<hh", max(-32767, min(32767, round(l * 32767))),
                            max(-32767, min(32767, round(r * 32767))))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(data))


# ---------------------------------------------------------------- assets

def render_plymouth(out: Path):
    logo = Image.new("RGB", (640, 480), BLACK)
    draw_cloud_badge(logo, (220, 110, 420, 250))
    draw = ImageDraw.Draw(logo)
    draw_text_centred(draw, 640, 275, [("98 ", "latin"), ("نظام", "arabic")], 40, WHITE)
    draw_text_centred(draw, 640, 340, [("Gabi98", "latin")], 20, "#C0C0C0")
    save_png(logo, out / "plymouth/logo.png")

    bar = Image.new("RGB", (1280, 16))
    for x in range(1280):
        t = 1 - abs(2 * x / 1279 - 1)
        colour = lerp(NAVY, TITLE_BLUE, t)
        for y in range(16):
            bar.putpixel((x, y), colour)
    save_png(bar, out / "plymouth/bar.png")

    for name, lines in (("shutdown", [("It's now safe to turn off your computer.", "latin"),
                                      ("يمكنك الآن إخراج الفلاشة.", "arabic")]),
                        ("restart", [("Restarting...", "latin")])):
        img = Image.new("RGB", (640, 480), BLACK)
        draw = ImageDraw.Draw(img)
        y = 240 - 30 * len(lines)
        for text, script in lines:
            draw_text_centred(draw, 640, y, [(text, script)], 28, ORANGE)
            y += 60
        save_png(img, out / ("plymouth/%s.png" % name))


def draw_pixel_text(draw, text, x, y, scale, gap, fill):
    for ch in text:
        for row, bits in enumerate(PIXEL_DIGITS[ch]):
            for col, bit in enumerate(bits):
                if bit == "1":
                    draw.rectangle((x + col * scale, y + row * scale,
                                    x + (col + 1) * scale - 1, y + (row + 1) * scale - 1), fill=fill)
        x += 3 * scale + gap


def render_globe(size):
    """Pixel globe in the 16-colour VGA palette: ocean, land, meridians, no letters."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    c = (size - 1) / 2
    r = size / 2 - 0.5
    meridians = (-60, 0, 60) if size < 32 else (-60, -30, 0, 30, 60)
    parallels = (0,) if size < 32 else (-40, 0, 40)
    for py in range(size):
        for px in range(size):
            x, y = (px - c) / r, (py - c) / r
            d = x * x + y * y
            if d > 1:
                continue
            if d > (1 - 1.6 / r) ** 2:
                img.putpixel((px, py), rgb(BLACK) + (255,))
                continue
            z = math.sqrt(1 - d)
            lon, lat = math.atan2(x, z), math.asin(-y)
            land = math.sin(3 * lon + 1.0) * math.cos(2 * lat) + 0.5 * math.sin(5 * lat + 2 * lon) > 0.55
            colour = "#008000" if land else "#0000FF"
            if land and x + y < -0.4:
                colour = "#00FF00"
            if not land and x + y > 0.9:
                colour = NAVY
            px_step = 1 / r
            on_grid = any(abs(x - math.sin(math.radians(m)) * math.sqrt(1 - y * y)) < px_step * 0.6
                          for m in meridians)
            on_grid = on_grid or any(abs(-y - math.sin(math.radians(p))) < px_step * 0.6 for p in parallels)
            if on_grid:
                colour = "#00FFFF"
            if (x + 0.45) ** 2 + (y + 0.45) ** 2 < 0.03:
                colour = WHITE
            img.putpixel((px, py), rgb(colour) + (255,))
    return img


def render_icons(out: Path):
    for size in (16, 32):
        img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        draw.rounded_rectangle((0, 0, size - 1, size - 1), radius=size // 5, fill=NAVY)
        scale, gap = (2, 1) if size == 16 else (4, 2)
        tw, th = 6 * scale + gap, 5 * scale
        draw_pixel_text(draw, "98", (size - tw) // 2, (size - th) // 2, scale, gap, WHITE)
        save_png(img, out / ("icons/start-button-%d.png" % size))
    for size in (16, 32, 48):
        save_png(render_globe(size), out / ("icons/gabi98-internet-%d.png" % size))
    logo = Image.new("RGBA", (48, 48), (0, 0, 0, 0))
    draw_cloud_badge(logo, (1, 6, 46, 41))
    save_png(logo, out / "icons/gabi98-logo-48.png")


def render_branding(out: Path):
    w, h = 32, 383
    img = Image.new("RGB", (w, h))
    for y in range(h):
        colour = lerp(NAVY, TITLE_BLUE, y / (h - 1))
        for x in range(w):
            img.putpixel((x, y), colour)
    # text drawn on a horizontal mask, then rotated to read bottom-to-top
    mask = Image.new("L", (h, w), 0)
    draw = ImageDraw.Draw(mask)
    # centred in the first 160 px of the mask = the bottom of the banner, like the Win98 menu
    draw_text_centred(draw, 160, 2, [("98 ", "latin"), ("نظام", "arabic")], 22, 255)
    img.paste(WHITE, (0, 0), mask.rotate(90, expand=True))
    save_png(img, out / "whisker/branding_98.png")


def render_xfwm_titles(out: Path):
    h = 18
    for state, start, end in (("active", NAVY, TITLE_BLUE), ("inactive", GREY, LIGHT_GREY)):
        for n, colour in ((1, start), (2, start), (4, end), (5, end)):
            write_xpm(Image.new("RGB", (4, h), colour), out / ("xfwm4/title-%d-%s.xpm" % (n, state)),
                      "title_%d_%s_xpm" % (n, state))
        # 64 bands of 4 px, the way a 256-colour display draws the Win98 caption
        grad = Image.new("RGB", (256, h))
        for x in range(256):
            colour = lerp(start, end, (x // 4) / 63)
            for y in range(h):
                grad.putpixel((x, y), colour)
        write_xpm(grad, out / ("xfwm4/title-3-%s.xpm" % state), "title_3_%s_xpm" % state)
        # xfwm4 4.20 stretches title-*-stretch over the whole bar when it exists;
        # title-3 alone is tiled with full_width_title and would restart every 256 px.
        write_xpm(grad, out / ("xfwm4/title-%s-stretch.xpm" % state), "title_%s_stretch_xpm" % state)


def note(freq):
    """Frequency of a note name like C5 (A4 = 440 Hz)."""
    steps = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}[freq[0]]
    return 440.0 * 2 ** ((steps + 12 * (int(freq[1:]) - 4)) / 12)


def synth(duration, events, noise=None):
    """Mix decaying sine events [(start s, freq Hz, amp, decay /s, pan -1..1)] into stereo samples."""
    n = round(duration * RATE)
    left, right = [0.0] * n, [0.0] * n
    fade_out = round(0.02 * RATE)
    for start, freq, amp, decay, pan in events:
        gl, gr = amp * (1 - pan) / 2 ** 0.5, amp * (1 + pan) / 2 ** 0.5
        for i in range(round(start * RATE), n):
            t = i / RATE - start
            env = math.exp(-decay * t) * min(1.0, t / 0.005)
            s = env * (math.sin(2 * math.pi * freq * t) + 0.25 * math.sin(4 * math.pi * freq * t))
            left[i] += gl * s
            right[i] += gr * s
    if noise:
        rng = random.Random(98)
        amp, decay = noise
        for i in range(n):
            s = amp * math.exp(-decay * i / RATE) * (rng.random() * 2 - 1)
            left[i] += s
            right[i] += s * 0.8
    for i in range(n - fade_out, n):
        k = (n - i) / fade_out
        left[i] *= k
        right[i] *= k
    return left, right


SOUNDS = {
    "desktop-login": (2.4, [(0.0, note("C5"), 0.22, 1.6, -0.3), (0.3, note("E5"), 0.22, 1.6, -0.1),
                            (0.6, note("G5"), 0.22, 1.6, 0.1), (0.9, note("C6"), 0.26, 1.3, 0.3)], None),
    "desktop-logout": (1.8, [(0.0, note("C6"), 0.22, 2.2, 0.3), (0.25, note("G5"), 0.22, 2.2, 0.1),
                             (0.5, note("E5"), 0.22, 2.2, -0.1), (0.75, note("C5"), 0.26, 2.0, -0.3)], None),
    "dialog-error": (0.6, [(0.0, 330.0, 0.35, 6.0, 0.0), (0.0, 349.2, 0.35, 6.0, 0.0)], None),
    "dialog-information": (0.8, [(0.0, note("A5"), 0.4, 5.0, 0.0), (0.0, note("E6"), 0.15, 6.0, 0.0)], None),
    "dialog-question": (0.7, [(0.0, note("G5"), 0.35, 7.0, -0.2), (0.18, note("C6"), 0.35, 6.0, 0.2)], None),
    "dialog-warning": (0.6, [(0.0, note("A5"), 0.35, 7.0, 0.2), (0.15, note("E5"), 0.35, 6.0, -0.2)], None),
    "trash-empty": (0.9, [(0.0, 110.0, 0.4, 8.0, 0.0)], (0.35, 6.0)),
    "battery-low": (1.0, [(0.0, 1000.0, 0.3, 12.0, 0.0), (0.3, 1000.0, 0.3, 12.0, 0.0),
                          (0.6, 1000.0, 0.3, 12.0, 0.0)], None),
}


def render_sounds(out: Path):
    base = out / "sounds/gabi98"
    base.mkdir(parents=True, exist_ok=True)
    (base / "index.theme").write_text(
        "[Sound Theme]\nName=Gabi98\nComment=Gabi98 original sounds\nDirectories=stereo\n\n"
        "[stereo]\nOutputProfile=stereo\n", encoding="utf-8")
    for name, (duration, events, noise) in SOUNDS.items():
        left, right = synth(duration, events, noise)
        write_wav(base / "stereo" / ("%s.wav" % name), left, right)


def main(argv):
    if len(argv) != 2:
        print("usage: render-assets.py OUTDIR", file=sys.stderr)
        return 2
    out = Path(argv[1])
    for render in (render_plymouth, render_icons, render_branding, render_xfwm_titles, render_sounds):
        render(out)
    print("assets written to %s (raqm: %s)" % (out, features.check("raqm")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
