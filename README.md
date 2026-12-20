# Gabi98

A Debian 13 (trixie) + XFCE system dressed in a Windows 98 look, built as a
bootable USB disk image on GitHub Actions. It boots on UEFI (with or without
Secure Boot) and legacy BIOS PCs, and keeps everything on the stick.

It contains no Microsoft files: the theme is Chicago95 (pinned commit) and all
other sounds and images are generated here (see `config/chicago95-98/SOURCES.md`).

To build, push to GitHub; the workflow lints, builds and boot-tests the image.
To write a stick, download the artifact and run `tools/write-usb.sh` on macOS.
Teacher guide (Arabic): [اقرأني.md](اقرأني.md)
