# Troubleshooting

## Start here

Run the general and graphics checks:

```bash
line-linux doctor
line-linux graphics
```

`doctor` checks the LINE install, Wine runtime, signatures and fonts. `graphics` checks X11/XWayland availability, WineD3D/OpenGL, the host renderer and obvious missing Wine runtime libraries.

## Duplicate LINE launchers

Wine can create extra LINE entries from Windows Start Menu shortcuts under `~/.local/share/applications/wine/`. The helper disables Wine's menu builder through both environment and prefix registry overrides, then removes only legacy shortcuts that reference that exact prefix. Other Wine prefixes, Liney and `line-desktop` are left alone.

Preview the cleanup first, then apply it:

```bash
line-linux desktop-cleanup --dry-run
line-linux desktop-cleanup
```

The cleanup also runs automatically when the helper launches LINE and during install, update or full repair.

## `CRYPT32.dll` / `NO_SIGNATURE`

Run:

```bash
line-linux repair --signatures
```

A Wine runtime migration can replace Wine DLLs and invalidate signatures. For a full compatibility refresh:

```bash
line-linux repair
```

## Wine Staging migration

Close LINE before running `line-linux update` or `line-linux repair` when the helper needs to migrate an older prefix. The helper aborts migration if it detects a running LINE process.

Before migration it creates and verifies a compressed backup under:

```text
~/.cache/line-linux-helper/prefix-backup-*.tar.gz
```

The backup is retained after success. If `wineboot -u` fails, the helper attempts to restore the original prefix. If automatic restoration also fails, preserve the backup and restore it manually.

## Graphics and renderer problems

Check:

```bash
line-linux graphics
```

Repair the managed WineD3D/OpenGL profile:

```bash
line-linux repair --graphics
```

The stable profile uses XWayland. It does not enable native Wine Wayland or DXVK. If the host renderer is reported as `llvmpipe`, `softpipe` or `swrast`, Linux is using a software renderer.

## Fonts are missing

Run:

```bash
line-linux repair --fonts
```

This reapplies the font rendering profile and emoji integration, and rebuilds the list of host font directories LINE sees.

## Emoji are blank or missing

`line-linux doctor` shows `Color emoji:`. If it reports `NOT INSTALLED`, run:

```bash
line-linux repair --fonts
```

It prints a warning when a build tool is missing. Color emoji need python3 with fontTools and a MinGW-w64 or Zig compiler, or `uv` to fetch both from PyPI. Restart LINE afterwards.

## Photos or videos do not open, or the viewer or call pop-up is white

```bash
line-linux repair --graphics
```

This sets per-application Wine DLL overrides: LINE's photo and video viewer (`LineMediaPlayer.exe`) uses the C++ runtime LINE ships instead of Wine's, and the viewer and the incoming-call pop-up (`LineCall.exe`) run without Wine's `dcomp.dll`. Restart LINE afterwards.

LINE 26.7 also needs the helper's `dwrite.dll` before it accepts its own viewer (see [Photo viewer on LINE 26.7](../README.md#photo-viewer-on-line-267)). If `line-linux doctor` shows `Color emoji: NOT INSTALLED`, that DLL is missing or out of date. Close LINE and run:

```bash
line-linux repair --fonts
```

## Downloads come with `:Zone.Identifier` files

Close LINE and run:

```bash
line-linux repair --fonts
```

This installs the helper's `dwrite.dll`, which stops new ones (see [`:Zone.Identifier` files next to downloads](../README.md#zoneidentifier-files-next-to-downloads)). It needs the same build tools as color emoji.

## Maximizing LINE on a secondary monitor moves it to the primary monitor

Wine computes `ptMaxPosition` relative to the primary monitor, and Wine 11.23's `SetWindowPlacement` conversion also turns LINE's unset `(-1,-1)` maximized position into the primary monitor's origin and picks the wrong monitor for work-area coordinates. The Nix package builds Wine with the patches in `patches/` (`ptmaxposition`, `window-placement` and `kwin-drag`) to fix maximizing/restoring on secondary monitors, dragging a maximized window out of maximize, and KWin interactive move edge cases; reinstall or upgrade the Nix package, then restart LINE. The non-Nix installer's pinned Kron4ek runner does not include these patches yet.

## Special characters or new emoji show as boxes

The helper builds `LineFallback.ttf` (DejaVu Sans + Noto Javanese/Tibetan/decorative scripts) and merges newer Noto Emoji glyphs into Twemoji. Reinstall the font profile after upgrading or if a symbol is still missing:

```bash
line-linux repair --fonts
```

This needs `DejaVu Sans`, the Noto script fonts (for example the Javanese and Tibetan Noto packages), and `python3` with `fontTools` (the helper can use `uv` to fetch the pinned `fontTools` wheel). Restart LINE afterwards. Emoji older than Unicode 15 stay colored; newer emoji added from Noto Emoji are monochrome until Twemoji adds color layers for them.

## File dialogs are still Wine dialogs, or Open folder does nothing

The helper's native file picker, host file manager and URL handlers need `libdbus-1` development headers and a MinGW-w64 or Zig compiler. Close LINE and run:

```bash
line-linux repair --native
```

Then check `line-linux doctor`: `Native integration:` should say `File picker / host apps`. Without the build tools, the helper falls back to Wine's built-in dialogs and keeps the rest of LINE working.

## Thai text input does not work

When `XMODIFIERS` is unset, the helper detects a running `fcitx5` or `IBus` daemon and passes its module variables to the LINE service. Make sure the IME daemon is running before launching LINE:

```bash
pgrep -a fcitx5 || pgrep -a ibus-daemon
line-linux launch
```

## LINE installs or starts but no window appears

Wine needs the X11 authority cookie to create an XWayland window. When `XAUTHORITY` is missing or unreadable, the helper recovers it from `systemctl --user show-environment`, `/run/user/<uid>/xauth_*` or `~/.Xauthority`, and passes it to Wine, the detached LINE service and the shadow helper.

Ensure the desktop session exported `DISPLAY` and `XAUTHORITY` to the user manager:

```bash
systemctl --user show-environment | grep -E '^(DISPLAY|XAUTHORITY)='
```

Then relaunch LINE with `line-linux launch`. A log line such as `Authorization required` or `nodrv_CreateWindow` means the cookie was missing; it is not a LINE login problem.

## LINE itself needs reinstall/update

```bash
line-linux update
```

This downloads the current bootstrap installer directly from LINE's official CDN.

## Collect basic diagnostics

```bash
line-linux doctor
line-linux graphics
```

When opening an issue, include the doctor output, distro name, desktop environment, session type and the exact LINE security dialog text. Do not upload account credentials or private signing keys.
