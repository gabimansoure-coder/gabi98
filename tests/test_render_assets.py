#!/usr/bin/env python3
"""Tests for build/render-assets.py (run: python3 -m unittest tests/test_render_assets.py -v)."""
import shutil
import subprocess
import sys
import tempfile
import unittest
import wave
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "build" / "render-assets.py"
SOURCES = ROOT / "config" / "chicago95-98" / "SOURCES.md"

SOUND_NAMES = ["desktop-login", "desktop-logout", "dialog-error", "dialog-information",
               "dialog-question", "dialog-warning", "trash-empty", "battery-low"]
EXPECTED = sorted(
    ["plymouth/logo.png", "plymouth/bar.png", "plymouth/shutdown.png", "plymouth/restart.png",
     "icons/start-button-16.png", "icons/start-button-32.png",
     "icons/gabi98-internet-16.png", "icons/gabi98-internet-32.png", "icons/gabi98-internet-48.png",
     "icons/gabi98-logo-48.png",
     "whisker/branding_98.png",
     "sounds/gabi98/index.theme"]
    + ["xfwm4/title-%d-%s.xpm" % (n, s) for n in range(1, 6) for s in ("active", "inactive")]
    + ["xfwm4/title-%s-stretch.xpm" % s for s in ("active", "inactive")]
    + ["sounds/gabi98/stereo/%s.wav" % n for n in SOUND_NAMES]
)


def hexrgb(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def render(outdir):
    subprocess.run([sys.executable, str(SCRIPT), str(outdir)], check=True,
                   stdout=subprocess.DEVNULL)


def listing(outdir):
    return sorted(p.relative_to(outdir).as_posix() for p in Path(outdir).rglob("*") if p.is_file())


def pixels(img, mode="RGB"):
    raw = img.convert(mode).tobytes()
    n = len(mode)
    return [tuple(raw[i:i + n]) for i in range(0, len(raw), n)]


def count_colour(img, rgb):
    return pixels(img).count(rgb)


class RenderAssetsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.out = Path(tempfile.mkdtemp())
        render(cls.out)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.out, ignore_errors=True)

    def img(self, rel):
        with Image.open(self.out / rel) as im:
            im.load()
            return im

    def test_all_files_present(self):
        self.assertEqual(listing(self.out), EXPECTED)

    def test_sizes(self):
        self.assertEqual(self.img("plymouth/logo.png").size, (640, 480))
        self.assertEqual(self.img("plymouth/shutdown.png").size, (640, 480))
        self.assertEqual(self.img("plymouth/restart.png").size, (640, 480))
        self.assertEqual(self.img("plymouth/bar.png").size, (1280, 16))
        self.assertEqual(self.img("whisker/branding_98.png").size, (32, 383))
        for s in ("active", "inactive"):
            self.assertEqual(self.img("xfwm4/title-3-%s.xpm" % s).size, (256, 18))
            for n in (1, 2, 4, 5):
                self.assertEqual(self.img("xfwm4/title-%d-%s.xpm" % (n, s)).size[1], 18)
        for n in (16, 32):
            self.assertEqual(self.img("icons/start-button-%d.png" % n).size, (n, n))
        for n in (16, 32, 48):
            self.assertEqual(self.img("icons/gabi98-internet-%d.png" % n).size, (n, n))
        self.assertEqual(self.img("icons/gabi98-logo-48.png").size, (48, 48))

    def test_gradient_endpoints(self):
        im = self.img("xfwm4/title-3-active.xpm").convert("RGB")
        self.assertEqual(im.getpixel((0, 9)), hexrgb("#000080"))
        self.assertEqual(im.getpixel((255, 9)), hexrgb("#1084D0"))
        im = self.img("xfwm4/title-3-inactive.xpm").convert("RGB")
        self.assertEqual(im.getpixel((0, 9)), hexrgb("#808080"))
        self.assertEqual(im.getpixel((255, 9)), hexrgb("#B5B5B5"))
        self.assertIn("#1084D0", (self.out / "xfwm4/title-3-active.xpm").read_text())

    def test_stretch_titles_match_title_3(self):
        # xfwm4 4.20 stretches title-*-stretch across the whole title bar (one
        # gradient edge to edge); title-3 alone would be tiled and restart every 256 px.
        for s in ("active", "inactive"):
            stretch = self.img("xfwm4/title-%s-stretch.xpm" % s).convert("RGB")
            self.assertEqual(stretch.size, (256, 18))
            self.assertEqual(list(pixels(stretch)),
                             list(pixels(self.img("xfwm4/title-3-%s.xpm" % s).convert("RGB"))), s)

    def test_solid_title_pieces(self):
        solid = {("1", "active"): "#000080", ("2", "active"): "#000080",
                 ("4", "active"): "#1084D0", ("5", "active"): "#1084D0",
                 ("1", "inactive"): "#808080", ("2", "inactive"): "#808080",
                 ("4", "inactive"): "#B5B5B5", ("5", "inactive"): "#B5B5B5"}
        for (n, s), colour in solid.items():
            im = self.img("xfwm4/title-%s-%s.xpm" % (n, s)).convert("RGB")
            self.assertEqual(set(pixels(im)), {hexrgb(colour)}, (n, s))

    def test_bar_cycles(self):
        im = self.img("plymouth/bar.png").convert("RGB")
        self.assertEqual(im.getpixel((0, 8)), hexrgb("#000080"))
        self.assertEqual(im.getpixel((1279, 8)), hexrgb("#000080"))
        self.assertEqual(im.getpixel((640, 8)), hexrgb("#1084D0"))

    def test_branding_gradient_and_text(self):
        im = self.img("whisker/branding_98.png").convert("RGB")
        self.assertEqual(im.getpixel((0, 0)), hexrgb("#000080"))
        self.assertEqual(im.getpixel((0, 382)), hexrgb("#1084D0"))
        self.assertGreater(count_colour(im, (255, 255, 255)), 50)

    def test_shutdown_colours(self):
        for name in ("shutdown", "restart"):
            im = self.img("plymouth/%s.png" % name).convert("RGB")
            total = im.width * im.height
            self.assertGreater(count_colour(im, hexrgb("#FF8000")), 200, name)
            self.assertGreater(count_colour(im, (0, 0, 0)) / total, 0.90, name)

    def test_logo_colours(self):
        im = self.img("plymouth/logo.png").convert("RGB")
        self.assertEqual(im.getpixel((0, 0)), (0, 0, 0))
        self.assertGreater(count_colour(im, hexrgb("#3A6EA5")), 5000)
        self.assertGreater(count_colour(im, (255, 255, 255)), 1000)
        small = self.img("icons/gabi98-logo-48.png").convert("RGB")
        self.assertGreater(count_colour(small, hexrgb("#3A6EA5")), 200)

    def test_start_button_colours(self):
        for n in (16, 32):
            opaque = [px[:3] for px in pixels(self.img("icons/start-button-%d.png" % n), "RGBA") if px[3] == 255]
            self.assertGreater(opaque.count(hexrgb("#000080")), n * n // 3)
            self.assertGreater(opaque.count((255, 255, 255)), n)

    def test_internet_icon_16_colours(self):
        for n in (16, 32, 48):
            colours = {px[:3] for px in pixels(self.img("icons/gabi98-internet-%d.png" % n), "RGBA") if px[3] > 0}
            self.assertLessEqual(len(colours), 16, n)
            self.assertIn(hexrgb("#0000FF"), colours)

    def test_index_theme(self):
        text = (self.out / "sounds/gabi98/index.theme").read_text()
        self.assertIn("[Sound Theme]", text)
        self.assertIn("Name=Gabi98", text)
        self.assertIn("Directories=stereo", text)

    def test_wav_format(self):
        for name in SOUND_NAMES:
            with wave.open(str(self.out / ("sounds/gabi98/stereo/%s.wav" % name))) as w:
                self.assertEqual(w.getnchannels(), 2, name)
                self.assertEqual(w.getframerate(), 44100, name)
                self.assertEqual(w.getsampwidth(), 2, name)
                dur = w.getnframes() / w.getframerate()
                self.assertGreaterEqual(dur, 0.3, name)
                self.assertLessEqual(dur, 3.0, name)
                frames = w.readframes(w.getnframes())
                self.assertTrue(any(frames), "%s is silent" % name)
        with wave.open(str(self.out / "sounds/gabi98/stereo/desktop-login.wav")) as w:
            self.assertAlmostEqual(w.getnframes() / w.getframerate(), 2.4, places=2)

    def test_sources_md_lists_everything(self):
        text = SOURCES.read_text(encoding="utf-8")
        for rel in EXPECTED:
            self.assertIn(rel, text)

    def test_deterministic(self):
        other = Path(tempfile.mkdtemp())
        try:
            render(other)
            self.assertEqual(listing(other), listing(self.out))
            for rel in listing(self.out):
                self.assertEqual((other / rel).read_bytes(), (self.out / rel).read_bytes(), rel)
        finally:
            shutil.rmtree(other, ignore_errors=True)


if __name__ == "__main__":
    unittest.main()
