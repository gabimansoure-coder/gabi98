# Gabi98

A Debian 13 (trixie) + XFCE system with a Windows 98 look, built as a
bootable USB disk image on GitHub Actions. It boots on UEFI (with or without
Secure Boot) and legacy BIOS PCs, and keeps everything on the stick.

It contains no Microsoft files: the theme is Chicago95 (pinned commit) and all
other sounds and images are generated here (see `config/chicago95-98/SOURCES.md`).

**Status:** the image builds and passes the three-mode QEMU boot test and the
visual check; real-hardware acceptance is pending on the teacher's Lenovo.

**Build:** push to GitHub; the workflow lints, builds and boot-tests the image.

**Tools (macOS):** `tools/download.sh` fetches the newest built image;
`tools/write-usb.sh <image.img.xz>` writes it to an external disk. It refuses
the internal disk and disks smaller than the image, and asks for the disk id
and then `YES` (or `ERASE` when the disk looks like a hard disk or still holds
files). Everything on the chosen disk is erased. The installed system updates
itself, so rewriting a Gabi98 stick is never needed for updates, and it erases
the user's files on it (the Mac sees only the stick's boot partition, not them).

**Guide:** teacher guide in Arabic: [اقرأني.md](اقرأني.md)
