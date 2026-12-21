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

XFCONF = OVERLAY / "etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml"
# Whisker 2.9 keeps its settings in xfconf under /plugins/plugin-1; a user rc file
# (this old save location) would be migrated and deleted at login, so none is shipped.
WHISKER_RC = OVERLAY / "etc/skel/.config/xfce4/panel/whiskermenu-1.rc"
WHISKER_BASE = "/plugins/plugin-1/"
PLUGIN_IDS = [1, 2, 14, 16, 9, 13, 3, 4, 5, 17, 10, 11, 12]
# Icon names that exist in the Chicago95 icon theme (checked against pinned commit 5da19b8).
CHICAGO_ICONS = {
    "org.xfce.mousepad", "libreoffice-writer", "applications-graphics", "galculator",
    "org.gnome.Mines", "applications-games", "multimedia-video-player", "utilities-terminal",
    "org.xfce.settings.manager", "org.xfce.taskmanager", "system-run", "system-search",
    "org.xfce.thunar", "thunderbird", "help-browser", "drive-harddisk", "computer",
    "folder-documents", "network-workgroup", "user-trash",
}


def xfconf_props(path):
    """Flatten an xfconf channel XML to {'/a/b': value}; arrays become lists of strings."""
    out = {}

    def walk(node, prefix):
        for child in node.findall("property"):
            key = prefix + "/" + child.get("name")
            if child.get("type") == "array":
                out[key] = [v.get("value") for v in child.findall("value")]
            elif child.get("value") is not None:
                out[key] = child.get("value")
            walk(child, key)

    walk(ET.parse(path).getroot(), "")
    return out


def check_props(name, expected, errors):
    path = XFCONF / (name + ".xml")
    if not path.is_file():
        errors.append("%s: missing" % rel(path))
        return {}
    try:
        props = xfconf_props(path)
    except ET.ParseError:
        return {}  # reported by check_xml
    for k, v in expected.items():
        if props.get(k) != v:
            errors.append("%s: %s is %r, expected %r" % (rel(path), k, props.get(k), v))
    return props


def check_panel():
    errors = []
    panel = XFCONF / "xfce4-panel.xml"
    props = check_props("xfce4-panel", {
        "/plugins/plugin-1": "whiskermenu", "/plugins/plugin-9": "showdesktop",
        "/plugins/plugin-5": "systray", "/plugins/plugin-17": "xkb", "/plugins/plugin-12": "clock",
        "/plugins/plugin-12/digital-format": "%I:%M %p",
        # time only, one line (3 = CLOCK_PLUGIN_DIGITAL_FORMAT_TIME in xfce4-panel 4.20)
        "/plugins/plugin-12/digital-layout": "3", "/plugins/plugin-12/digital-time-format": "%-I:%M %p",
        # language as theme-font text, "EN"/"AR"/"HE" (2 = system font, 1 = language name)
        "/plugins/plugin-17/display-type": "2", "/plugins/plugin-17/display-name": "1",
        "/panels/panel-1/position": "p=8;x=0;y=0", "/panels/panel-1/position-locked": "true",
        "/panels/panel-1/size": "28", "/panels/panel-1/icon-size": "16",
        "/panels/panel-1/length": "100", "/panels/panel-1/mode": "0",
        "/panels/panel-1/background-style": "0",
    }, errors)
    if props:
        ids = props.get("/panels/panel-1/plugin-ids")
        if ids != [str(i) for i in PLUGIN_IDS]:
            errors.append("%s: plugin-ids is %r, expected %r" % (rel(panel), ids, PLUGIN_IDS))
        for i in PLUGIN_IDS:
            if "/plugins/plugin-%d" % i not in props:
                errors.append("%s: no string property for plugin-%d" % (rel(panel), i))
    check_props("keyboard-layout", {
        "/Default/XkbDisable": "false", "/Default/XkbLayout": "us,ara,il",
        "/Default/XkbOptions/Group": "grp:alt_shift_toggle"}, errors)
    check_props("xsettings", {
        "/Net/ThemeName": "Chicago95", "/Net/IconThemeName": "Chicago95",
        "/Net/SoundThemeName": "gabi98",
        "/Net/EnableEventSounds": "true", "/Net/EnableInputFeedbackSounds": "true", "/Gtk/FontName": "Helvetica 8",
        "/Xft/Antialias": "0", "/Xft/Hinting": "1",
        "/Gtk/CursorThemeName": "Chicago95_Cursor_White"}, errors)
    check_props("xfwm4", {
        "/general/theme": "Chicago95", "/general/title_font": "Helvetica Bold 8",
        "/general/show_dock_shadow": "false", "/general/show_frame_shadow": "false",
        "/general/show_popup_shadow": "false", "/general/title_shadow_active": "false",
        "/general/title_shadow_inactive": "false"}, errors)
    check_props("xfce4-desktop", {
        "/desktop-icons/file-icons/show-removable": "false", "/desktop-icons/file-icons/show-home": "false",
        "/desktop-icons/file-icons/show-trash": "false", "/desktop-icons/file-icons/show-filesystem": "false"}, errors)
    desk = XFCONF / "xfce4-desktop.xml"
    if desk.is_file():
        dprops = xfconf_props(desk)
        styles = [v for k, v in dprops.items() if k.endswith("/image-style")]
        if not styles or any(v != "0" for v in styles):
            errors.append("%s: image-style must be 0 everywhere" % rel(desk))
        colours = [v for k, v in dprops.items() if k.endswith("/rgba1")]
        if not colours or any([float(x) for x in c] != [0.0, 0.5, 0.5, 1.0] for c in colours):
            errors.append("%s: rgba1 must be 0,0.5,0.5,1 (#008080)" % rel(desk))
    # libxfce4ui 4.20 wipes /commands/custom at login unless override is true
    check_props("xfce4-keyboard-shortcuts", {
        "/commands/custom/override": "true",
        "/commands/custom/Super_L": "xfce4-popup-whiskermenu",
        "/commands/custom/<Primary><Alt>n": "mousepad",
        "/commands/custom/<Primary><Alt>t": "exo-open --launch TerminalEmulator"}, errors)
    check_props("thunar", {"/default-view": "ThunarDetailsView"}, errors)
    check_props("xfce4-notifyd", {"/theme": "Chicago95", "/expire-timeout": "4",
                                  "/do-not-disturb": "false"}, errors)
    check_props("xfce4-session", {"/general/SaveOnExit": "false"}, errors)
    check_props("xfce4-power-manager", {"/xfce4-power-manager/show-tray-icon": "1",
                                        "/xfce4-power-manager/power-button-action": "4",
                                        "/xfce4-power-manager/logind-handle-power-key": "false",
                                        # autologin: closing the lid must not end at a password prompt
                                        "/xfce4-power-manager/lock-screen-suspend-hibernate": "false"}, errors)
    if WHISKER_RC.exists():
        errors.append("%s: must not exist (Whisker settings live in xfce4-panel.xml)" % rel(WHISKER_RC))
    if props:
        pinned = {"button-title": "Start", "show-button-title": "true", "show-button-icon": "true",
                  "button-icon": "/usr/share/gabi98/start-button.png",
                  "view-mode": "2", "menu-width": "416", "menu-height": "383",
                  "launcher-show-name": "true", "launcher-show-description": "false",
                  "position-search-alternate": "false", "position-commands-alternate": "true",
                  "position-categories-alternate": "false",
                  "show-command-settings": "true", "show-command-lockscreen": "false",
                  "show-command-switchuser": "false", "show-command-logoutuser": "false",
                  "show-command-restart": "true", "show-command-shutdown": "true",
                  "show-command-suspend": "false", "show-command-hibernate": "false",
                  "show-command-logout": "true", "show-command-menueditor": "false",
                  "show-command-profile": "false",
                  "command-shutdown": "xfce4-session-logout --halt"}
        for k, v in pinned.items():
            if props.get(WHISKER_BASE + k) != v:
                errors.append("%s: %s%s is %r, expected %r" % (rel(panel), WHISKER_BASE, k,
                                                             props.get(WHISKER_BASE + k), v))
        want = ["firefox-esr.desktop", "thunar.desktop", "org.xfce.mousepad.desktop", "mtpaint.desktop",
                "galculator.desktop", "org.gnome.Mines.desktop", "sol.desktop"]
        if props.get(WHISKER_BASE + "favorites") != want:
            errors.append("%s: %sfavorites is %r, expected %r" % (rel(panel), WHISKER_BASE,
                                                                props.get(WHISKER_BASE + "favorites"), want))
    for p in files(OVERLAY, ["*.desktop"]):
        for line in p.read_text(encoding="utf-8").splitlines():
            if line.startswith("Icon="):
                icon = line[5:].strip()
                if icon not in CHICAGO_ICONS and not icon.startswith("gabi98-"):
                    errors.append("%s: Icon=%s is not a known Chicago95 or gabi98-* icon" % (rel(p), icon))
    return errors


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--packages-index", default=None)
    args = ap.parse_args()
    errors = []
    errors += check_packages(Path(args.packages_index) if args.packages_index else None)
    for fn in (check_xml, check_desktop, check_sources, check_forbidden, check_xkb, check_panel):
        errors += fn()
    if errors:
        for e in errors:
            print("ERROR: " + e)
        return 1
    print("LINT OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
