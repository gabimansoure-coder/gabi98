# Gabi98 USB — execution ledger extract (2026-12-20 → 2026-12-21)

Decisions the executor made on the teacher's behalf while running the plan, and every per-task finding reviewers rated Minor and deferred. Extracted verbatim from the SDD ledger before the workspace was deleted; the git history is the record of the code.

## Rulings (in the order made)

- R1: render-assets.py writes XPM colours as uppercase `#RRGGBB` — check-theme greps `#1084D0` — costs a grep mismatch if wrong.
- R2: T5 adds, for every `Icon=` name in overlay .desktop files missing from Chicago95, a same-named copy of the closest Chicago95 icon (e.g. folder-documents←folder, drive-harddisk←drive-harddisk if present else harddrive) at 16/32/48, listed in SOURCES.md — keeps T4 names stable — costs a slightly off icon.
- R3: overlay ships /etc/firefox-esr/policies/policies.json; chroot-configure.sh also symlinks /usr/lib/firefox-esr/distribution/policies.json → it when that path has no file — Firefox reads the distribution dir for sure — costs nothing if redundant.
- R4: gabi98-ready writes its lines to /tmp/gabi98-ready (not /run) and to /dev/ttyS0 via sudo tee when present — /run is root-only — no cost.
- R5: build with Recommends enabled (`--aptopt='Apt::Install-Recommends "true"'`), add `xfonts-base` to desktop.txt, and purge `os-prober` in chroot-configure before update-grub (grub-common recommends it) — a no-recommends desktop risks X failing to start — costs a larger image (fits in 16 GiB).
- R6: useradd groups = sudo,audio,video,netdev,plugdev,lpadmin,bluetooth,dialout,cdrom (no scanner) — group must exist — no cost.
- R7: creating the public GitHub repo in T1 is covered by the approved design (§7 "عامًّا", teacher approved 20/12) — proceed without a new ask.
- R8: T10's implementer writes the docs only; the controller runs tools/download.sh + tools/write-usb.sh with the teacher present (sudo + disk confirmation are theirs) — destructive step stays with the human.
- R9: Task 2 also adds to the lint job: `apt-get install python3-arabic-reshaper python3-bidi fonts-noto-core` and a step `python3 -m unittest discover -s tests -p 'test_*.py' -v` — the Mac lacks raqm/reshaper so CI is where Arabic shaping is really exercised — costs a few CI seconds.
- R10 (Task 3 finding 1, plan-conflict): git cannot store mode 0440; the build owns it — chroot-configure.sh (Task 6 Step 3) does `chmod 0440 /etc/sudoers.d/gabi98` and Task 6's check-image.sh must assert `stat -c %a` == 440. Carried into Task 6 dispatch. Costs nothing if redundant; a missed chmod would be caught by check-image.
- R11 (Task 4 finding 3): add a login-time script `gabi98-desktop-colour` (autostart, after xfsettingsd) that sets color-style=0/image-style=0/rgba1 teal for every connected output from `xrandr`; keep the static XML list as the no-xrandr fallback; honours GABI98_FAKE_OUTPUTS + GABI98_DRYRUN for a bash-3.2 test — the design promises a teal solid desktop on any 2016+ PC and xfdesktop 4.20 has no wildcard monitor key — costs one small script; a wrong ruling costs only a wallpaper on exotic outputs.
- R12 (Task 4 ⚠️, plan-level): Whisker's built-in command labels (Log Out / Restart / Shut Down, no ellipsis) and its category tree stand in for the Win98 Start-menu entries; the Win98 names the spec lists appear as launchers/favourites (Run..., Find, Help) — patching whiskermenu strings is out of scope; Task 8's visual pass may revisit — costs a cosmetic gap in the Start menu's bottom row.
- R13 (Task 5): Chicago95's libreoffice iconset build.sh needs 7za; build the zip directly with `zip -qr` from Extras/libreoffice-chicago95-iconset/Chicago95-theme/iconsets/c95/ instead of running build.sh — avoids a p7zip dependency — costs nothing (same contents).
- R14 (Task 6): useradd groups = R6 list (sudo,audio,video,netdev,plugdev,lpadmin,bluetooth,dialout,cdrom) plus `scanner` only if the group exists (brief Step 5 note); lpadmin/bluetooth exist once cups/bluez are installed — groups created by packages during mmdebstrap.
- R15 (Task 6): check-image.sh's shim comparison — Debian's shim-signed ships /usr/lib/shim/shimx64.efi.signed; grub-install --removable copies it to EFI/BOOT/BOOTX64.EFI; compare sha256 of those two; the signed GRUB lives at EFI/BOOT/grubx64.efi and EFI/debian/grubx64.efi; the stub grub.cfg under EFI/debian/ contains `search.fs_uuid`. If a path differs in trixie, the implementer records the real one.
- R16 (supersedes R8 in part): teacher (asleep) asked to finish everything incl. writing the connected drive. Controller looked at the target: the only external disk is a 1 TB WD "Elements" USB HDD (disk4, exFAT) holding 265 files / 482 MB of the teacher's exam folders dated today (Grade 10 home exams, Grade 9 exam 20-12-2026). Also raw-disk write needs sudo, and sudo needs a password only the teacher can type. Ruling: DO NOT write that drive; finish Tasks 6–10 + final review + merge; hand the one write command to the teacher for the morning with the warning about the Elements contents and the 32 GB+ stick recommendation. Cost if wrong: one morning's delay; the alternative risked today's exam files.
- R17 (Task 6 concern): glibc has no ar_IL locale; use ar_JO.UTF-8 in place of ar_IL.UTF-8 (same region/time conventions; UI stays en_US) in config/overlay/etc/locale.gen, and chroot-configure must assert every requested locale exists after locale-gen (`localedef --list-archive`) so a skipped locale fails the build — cost: nil.
- R18 (Task 7, plan-mandated finding 2): spec §11 requires the READY screenshot to show the Start button and the desktop icons; the brief's teal/grey thresholds cannot detect either. Ruling: keep the two thresholds AND add region assertions — the left icon column (x<100, y<400) must have ≥ 3 % non-teal pixels and the bottom-left Start area (x<60, bottom 28 rows) must contain dark non-grey pixels; selftest gets a teal-only negative and a panel-without-Start negative. Cost if wrong: a stricter check that a future layout change (e.g. Task 8 moving icons) must update — acceptable because Task 8 reruns the matrix.
- R19 (Task 8): Whisker defaults must live where Whisker 2.9 reads them without a login-time restore: ship them as xfconf properties under /plugins/plugin-1/* in skel xfce4-panel.xml and/or as a system default /etc/xdg/xfce4/panel/whiskermenu-1.rc (loaded as defaults, never deleted); remove the .xsessionrc block; gabi98-ready reports START_TITLE=<xfconf button-title> and WHISKER_USER_RC=<0|1>; boot-test asserts START_TITLE=Start in every READY (incl. boot 2 after the power cut) and WHISKER_USER_RC=0 on boot 2. "A user change survives re-login" is proven by construction (no restore path) plus the Task 10 real-hardware checklist item (change a Start-menu setting, log out/in). Cost if wrong: one more CI round.
- R20 (Task 9): after R16 (the connected 1 TB WD Elements HDD full of exam files is "external, physical" and would pass the plan's refusals), write-usb.sh must also show each candidate disk's volumes with an item count for mounted ones and, when the chosen disk reports `Removable Media: Fixed` or has a mounted non-empty volume, demand the word `ERASE` instead of `YES` after printing what it holds. Tests get one such case. Cost if wrong: one extra prompt on an unusual stick.
- R21 (Task 10): the guide is the teacher-facing deliverable and the fix touches the same paragraph, so two wording items ride along in this round: drop the time-bound "تحذير الليلة" (name the disk instead), and lead the no-Wi-Fi line with the tray network icon since the Control Panel → Network path is unverified (reviewer ⚠️). Cost if wrong: nil.
- R11 amended (final review): paint teal only once per output name (flag under ~/.config/gabi98/), never on every login — the original cost analysis missed persistence. Cost if wrong: an output whose flag was set but whose xfconf property was lost shows xfdesktop's default colour until the teacher sets it.
- R22 (final review fix wave): the single fix wave covers Important 1–5 and these ride-alongs because each is a one-liner the teacher would hit in the first week: download.sh removes older images after a verified download (keeps the guide's glob valid); clock format %-I:%M %p (Win98 shows no leading zero); xfce4-power-manager lock-screen-suspend-hibernate=false (autologin machine, lid close must not ask for a password); TLP USB_AUTOSUSPEND=0 in /etc/tlp.d (the root disk is a USB stick; tlp is in hardware.txt). Deferred: LibreOffice icon style, licence texts, checklist touchpad/display items. Cost if wrong: a slightly larger fix diff to re-review.
- R23 (declined-to-judge lines ruled): Starfield absent — xscreensaver has no Starfield, Pipes+Maze stand (spec §5 adjusted); nm-applet password storage — Lenovo checklist item covers it; TLP USB autosuspend — handled in R22; xscreensaver autostart — unobservable in CI, Lenovo; identical root UUID on two sticks — single-user scope, out; lxpolkit+mate-polkit duplicate agents — deferred minor; commit=60 — spec-mandated; notification policy — deliberate (Task 8 d); diagnostic commit + revert — kept, history is honest.
- R24 (finish): the teacher's standing instruction before sleeping was "finish everything"; the integration step is therefore executed without a menu: fast-forward merge of 2026-12-20-gabi98-usb into main locally, local tests re-run on main, main pushed, GitHub default branch set to main; the feature branch is KEPT (not deleted) so nothing is lost and the teacher can inspect or revert; the ledger's rulings and deferred minors are committed as docs/superpowers/plans/2026-12-20-gabi98-usb-ledger.md before the merge so they outlive the workspace. Cost if wrong: one `git reset`/branch switch for the teacher.

## Deferred minors (by task)

- Task 1: minor (deferred): lint.py SOURCES check is substring match (`p.name not in text`); use word-boundary/backtick match.
- Task 1: minor (deferred): lint.py check_desktop flattens keys across groups (Exec in a [Desktop Action] satisfies it).
- Task 1: minor (deferred): lint.py traceback when --packages-index path missing; add is_file() check.
- Task 1: minor (deferred): lint.py case-sensitive media globs (*.PNG escapes).
- Task 1: minor (deferred): lint strips whitespace that the build pipeline grep/sed would not; reject leading/trailing whitespace in package lists (or strip in build-image.sh).
- Task 1: minor (deferred): build.yml lacks `permissions: contents: read`.
- Task 2: minor (deferred): test_shutdown_colours does not assert orange pixels in the lower (Arabic) half; load_font falls back silently to Pillow default.
- Task 2: minor (deferred): no test of the C5 E5 G5 C6 arpeggio frequencies in desktop-login.wav.
- Task 2: minor (deferred): three near-identical putpixel gradient loops (bar/branding/title) and a repeated run list; extract a gradient helper.
- Task 2: minor (deferred): SOURCES.md "Kept from Chicago95" table rows have 2 cells under a 3-column header.
- Task 2: minor (deferred): test name test_internet_icon_16_colours covers 16/32/48; misleading comment at the title banding; weak branding text test; substring SOURCES match; `from bidi.algorithm import get_display` may need `from bidi import get_display` on newer python-bidi.
- Task 3: minor (deferred): growpart exit-1 tolerance untested (stub growpart exiting 1 then 2 with DRYRUN unset).
- Task 3: minor (deferred): build.yml shellcheck file list is hand-written (tools/*.sh dropped; Task 9 re-adds) — a find-based list would be sturdier.
- Task 3: minor (deferred): /etc/hosts lacks a `::1 localhost ip6-localhost ip6-loopback` line.
- Task 3: minor (deferred): firstboot derives the disk by name parsing instead of `lsblk -no PKNAME` (works for sdX/nvme/mmcblk; unrecorded deviation, now recorded here).
- Task 3: minor (deferred): polkit rule lacks `subject.local && subject.active` guard; dispatcher variable named `type`.
- Task 4: minor (deferred): xfce4-desktop.xml has nine identical ~10-line monitor blocks; generate or template.
- Task 4: minor (deferred): gabi98-host-disks opens a partition read-write if it was already mounted rw before (udisksctl errors, findmnt still finds it); check options or refuse.
- Task 4: minor (deferred): hidpi tests lack the 2559 boundary and the no-xrandr default case.
- Task 4: minor (deferred): gabi98-hidpi / gabi98-ready login race (5 s sleep + default 1 is acceptable).
- Task 5: minor (deferred): dangling-symlink cleanup drops xfwm4/org.xfce.xfwm4/gnome-window-manager/kwin/org.xfce.panel.windowmenu/tasklist icons (pointed at preferences-system-windows.*) → add aliases to a Chicago95 window icon; note the loss in SOURCES.md.
- Task 5: minor (deferred): xfwm4_hidpi/title-*.xpm stay stock flat #000080 (not our gradient); at scale 2 the title bar differs → copy 2× scaled XPMs or remove the dir (Task 8 may handle).
- Task 5: minor (deferred): check-theme "start-here is our logo" compares two loop outputs with each other; compare against a regenerated resize instead and cover SVG/other sizes.
- Task 5: minor (deferred): gtk-3.0/apps/mate.css still references deleted branding_C95_aliased.png; add a "no CSS references a missing banner" assertion.
- Task 5: minor (deferred): `done < <(find …)` masks a find failure; FORBIDDEN regex duplicated in script and test; idempotence (second run fails at patch dry-run) undocumented.
- Task 6: minor (deferred): packages() runs inside a command substitution so sed/grep failures are swallowed → assign to a variable first.
- Task 6: minor (deferred): hand-made /dev/loopNpX nodes and by-uuid link never removed (harmless in --rm container).
- Task 6: minor (deferred): cleanup traps — WORK not removed on failure; a failed umount in cleanup (lib.sh) or check-image.sh skips losetup -d / rm -rf and masks the exit status.
- Task 6: minor (deferred): assert_grub_efi can fail without a FAIL line under pipefail; could compare the stub's UUID with p3's.
- Task 6: minor (deferred): assert_firstboot accepts a dangling symlink; assert_packages checks Package: not Status: installed.
- Task 6: minor (deferred): sounds copy should use cp -rT to avoid nesting; cp -a overlay resets /etc/sudoers.d and /etc/polkit-1/rules.d dir modes; /home/gabi gets skel's 0755 (plan-mandated) instead of 0700.
- Task 6: minor (deferred): no check that root's /boot/efi is empty before the ESP is mounted over it.
- Task 6: minor (deferred): assert_icon_caches compares cache mtime only with index.theme (weak proxy); compare with newest file in theme (`find -newer`).
- Task 6: minor (deferred): dpkg excludes list observed names, not the whole FORBIDDEN regex; a new forbidden-named icon in a future package would reappear on upgrade until a pattern is added.
- Task 6: minor (deferred): check_locales assumes `xx_YY.CHARSET` entries and passes silently on an empty locale.gen (check-image pins the three locales anyway).
- Task 7: minor (deferred): gabi98-ready:44 truncates the boot counter with `>` before fsync — a cut mid-write resets it to 1; write temp + fsync + mv.
- Task 7: minor (deferred): the xfdesktop-wait loop in gabi98-ready:23-31 has no unit test and never actually waited in CI (DESKTOP_WAIT=0); stub xwininfo in tests/test_scripts.sh.
- Task 7: minor (deferred): MOUNTED_NONUSB sampled once at READY; a late automount (udisks/thunar-volman) is not seen — re-read before system_powerdown.
- Task 7: minor (deferred): build.yml:74 `always()` keeps the test job running after a manual cancel; use `!cancelled() && (...)`.
- Task 7: minor (deferred): HOME_SIZE_MB=14222 vs threshold 14000 — 1.6 % headroom; Task 9/10 owner of the threshold should note df excludes 5 % reserved blocks.
- Task 7: minor (deferred): Secure Boot state inferred, not asserted — add SB= (from /sys/firmware/efi/efivars/SecureBoot-*) to the ready report and assert in uefi-sb mode.
- Task 7: minor (deferred): in a --crash run shot-10/30/60 come from boot 2 (logged); die before prepare_disk follows the existing OVMF-check pattern.
- Task 8: minor (deferred): .xsessionrc `mkdir && cp` under Xsession's set -e could abort login — moot once the block is removed.
- Task 8: minor (deferred): keyboard-shortcuts override=true freezes defaults at libxfce4ui 4.20.1; note it in the file comment.
- Task 8: minor (deferred): plan Step 1/2/3 checkboxes under Task 8 still unticked.
- Task 8: minor (deferred): diagnostic commit d557414 and revert d562deb remain in history (net nil); squash only if history matters at finish.
- Task 8: minor (deferred): marker is touched when the colour script exits but xfdesktop repaints asynchronously; the 2 s sleep covers it.
- Task 8: minor (deferred): Whisker 2.9.2's xfconf layout for search-actions/action-N not verified; only the two search actions would be lost if wrong.
- Task 9: minor (deferred): silent exits under set -e/pipefail in check_disk/info_field/xz list pipelines hide the friendly messages.
- Task 9: minor (deferred): test hooks GABI98_FAKE_* honoured in real mode; a stale export could disable the size check — honour only with --dry-run or warn.
- Task 9: minor (deferred): item count includes hidden files (.fseventsd, .Spotlight-V100, .Trashes) so a plain stick often needs ERASE (fails safe).
- Task 9: minor (deferred): `-q '.[0].databaseId'` may print null on an empty list; use `// empty`.
- Task 9: minor (deferred): mv loop not atomic across files; real write sequence (unmount, dd, sync, eject) untested (no sudo/dd/xz stubs); typed-id ≠ argv-id untested; fake diskutil list ignores args and includes disk0.
- Task 9: minor (deferred): a transient `gh api` failure in the artifact walk exits download.sh (loud, fails closed).
- Task 9: minor (deferred): if `diskutil list diskM` fails inside `$(volumes_of …)` the APFS volumes are silently missing (fails open, very unlikely) — treat failure as unknown → ERASE.
- Task 10: minor (deferred): "الكتابة تستغرق عدّة دقائق" has no measured source (xz 1.36 GB → 17 GB over USB 3 ≈ 3–6 min; plausible).
- Task 10: minor (deferred): long Start-menu name list may push the guide past one printed page; "من Terminal وفي مجلّد المشروع" lacks a cd hint; "←" arrows inside RTL text may render reversed.
- Task 10: minor (deferred): the sentence after the write-command fence has no blank line before it (cosmetic); the hidpi "changeable from Control Panel" claim unverified by the reviewer (gabi98-hidpi sets xfconf WindowScalingFactor; editable in Appearance → Settings).
- Final: minor (deferred): HOSTDISK_HIDDEN counts every lsblk TYPE=disk — on an eMMC machine mmcblk0boot0/1 and an inserted SD card inflate the number (CI asserts =1 only in the VM; a wrong number on hardware, not a failure).
- Final: minor (deferred): gabi98-refresh-efi runs grub-install onto FAT with no backup/rollback — same risk as Debian's own grub-efi postinst; the next dpkg run retries.
- Final: minor (deferred): gabi98-hidpi / gabi98-desktop-colour write flag files under $HOME even with GABI98_DRYRUN=1.
- Final: minor (deferred): a failed EFI refresh reaches apt only as stderr text (by design of `|| true`); nothing tells the teacher.
- Final: minor (deferred): BIOS GRUB core and /boot/grub/i386-pc modules are never refreshed after a grub upgrade while update-grub regenerates grub.cfg (small module/config mismatch risk on BIOS boots).
- Final: minor (deferred): polkit still allows other udisks clients to mount host disks rw (none installed); built-in SD readers now count as host disks (hidden, ro via Host Disks) — one guide line would help.

## Unproven until real hardware

- Final: unproven until the Lenovo (not blockers): an ro mount of a HintIgnore device through Host Disks; a real EFI refresh (corrupt a hash on a test stick and run gabi98-refresh-efi).
