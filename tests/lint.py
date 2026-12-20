#!/usr/bin/env python3
"""Repository lint: package names, XML, .desktop files, asset provenance, xkb, forbidden names.

Usage: python3 tests/lint.py [--packages-index PATH]
Exit 0 and print LINT OK when clean; otherwise one ERROR line per finding.
Standard library only.
"""
import argparse
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OVERLAY = ROOT / "config" / "overlay"
CHICAGO = ROOT / "config" / "chicago95-98"
SOURCES = CHICAGO / "SOURCES.md"
DEFAULT_INDEX = Path.home() / ".cache" / "gabi98" / "Packages-trixie.txt"
FORBIDDEN = re.compile(r"win9[58]|windows|microsoft|msft|w95", re.I)
XKB_FILE = OVERLAY / "etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/keyboard-layout.xml"


def rel(p):
    return p.relative_to(ROOT).as_posix()


def files(base, patterns):
    if not base.is_dir():
        return []
    return sorted(p for pat in patterns for p in base.rglob(pat) if p.is_file())


def check_packages(index_path):
    lists = sorted((ROOT / "config" / "packages").glob("*.txt"))
    if not lists:
        return ["config/packages: no package lists found"]
    if index_path is None:
        if DEFAULT_INDEX.is_file():
            index_path = DEFAULT_INDEX
        else:
            print("WARN: no packages index (use --packages-index or cache %s); package names not checked" % DEFAULT_INDEX)
            return []
    known = set()
    with open(index_path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.startswith("Package: "):
                known.add(line[9:].strip())
    errors = []
    for lst in lists:
        for n, line in enumerate(lst.read_text(encoding="utf-8").splitlines(), 1):
            name = line.strip()
            if not name or name.startswith("#"):
                continue
            if name not in known:
                errors.append("package %s not in trixie (%s:%d)" % (name, rel(lst), n))
    return errors


def check_xml():
    errors = []
    for p in files(OVERLAY, ["*.xml"]):
        try:
            ET.parse(p)
        except ET.ParseError as e:
            errors.append("%s: XML not well-formed: %s" % (rel(p), e))
    return errors


def check_desktop():
    errors = []
    for p in files(OVERLAY, ["*.desktop"]):
        keys = set()
        has_header = False
        for line in p.read_text(encoding="utf-8").splitlines():
            if line.strip() == "[Desktop Entry]":
                has_header = True
            elif "=" in line and not line.lstrip().startswith("#"):
                keys.add(line.split("=", 1)[0].strip().split("[")[0])
        if not has_header:
            errors.append("%s: missing [Desktop Entry]" % rel(p))
            continue
        for k in ("Type", "Name"):
            if k not in keys:
                errors.append("%s: missing key %s" % (rel(p), k))
        if "Exec" not in keys and "URL" not in keys:
            errors.append("%s: missing key Exec or URL" % rel(p))
    return errors


def check_sources():
    media = files(OVERLAY, ["*.png", "*.xpm", "*.wav", "*.svg"]) + files(CHICAGO, ["*.png", "*.xpm", "*.wav", "*.svg"])
    if not media:
        return []
    if not SOURCES.is_file():
        return ["%s missing but %d media files exist" % (rel(SOURCES), len(media))]
    text = SOURCES.read_text(encoding="utf-8")
    return ["%s: not listed in %s" % (rel(p), rel(SOURCES)) for p in media if p.name not in text]


def check_forbidden():
    if not OVERLAY.is_dir():
        return []
    return ["%s: forbidden name pattern" % rel(p) for p in sorted(OVERLAY.rglob("*"))
            if FORBIDDEN.search(p.relative_to(OVERLAY).as_posix())]


def check_xkb():
    if not XKB_FILE.is_file():
        print("WARN: %s does not exist yet" % rel(XKB_FILE))
        return []
    text = XKB_FILE.read_text(encoding="utf-8")
    return ["%s: missing %s" % (rel(XKB_FILE), s) for s in ("us,ara,il", "grp:alt_shift_toggle") if s not in text]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packages-index", default=None)
    args = ap.parse_args()
    errors = []
    errors += check_packages(Path(args.packages_index) if args.packages_index else None)
    for fn in (check_xml, check_desktop, check_sources, check_forbidden, check_xkb):
        errors += fn()
    if errors:
        for e in errors:
            print("ERROR: " + e)
        return 1
    print("LINT OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
