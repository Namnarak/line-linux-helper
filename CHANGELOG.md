# Changelog

## 0.8.3 — 2569-12-31

- Stop the prefix refresh from starting LINE through its autostart entry before the DLLs are signed, which showed `NO_SIGNATURE` and left `launch` waiting.

## 0.8.2 — 2569-12-31

- Refresh and re-sign the LINE prefix at launch when the Wine build changes, so LINE no longer fails with `Security verification failed ... NO_SIGNATURE`.
- Keep the fixed-size LINE sign-in window from being tiled or maximized when it is dragged to a screen edge.
- Prevent Wine from generating duplicate LINE menu shortcuts and reconcile legacy shortcuts created by this helper prefix.

## 0.8.1 — 2569-12-31

- Stop a leftover `wineserver` from a different Wine build before launching. Switching between runners with the same version (stock and patched 11.23) no longer fails with `wine client error: version mismatch`.

## 0.8.0 — 2026-12-29

- Patch the Nix Wine 11.23 build with the KWin multi-monitor fixes (`patches/wine-11.23-ptmaxposition.patch` from `edemir206/wine-kwin-multimonitor-fix`, LGPL-2.1-or-later): keep a window maximized on a secondary monitor there, convert `SetWindowPlacement` work-area coordinates against the window's monitor instead of turning the unset `(-1,-1)` maximized position into the primary monitor's origin, and rebase patches 0002–0004 for KWin's dropped configure/state requests and interactive move/resize edge cases, including dragging a maximized window out of maximize (`patches/wine-11.23-kwin-drag.patch`).

## 0.7.2 — 2026-12-28

- Fix special-character boxes in LINE names and messages: build `LineFallback.ttf` from DejaVu Sans plus Noto Javanese, Tibetan and other decorative script fonts, and map `Segoe UI Symbol`, `Segoe UI Historic`, `Javanese Text` and `Microsoft Himalaya` to it.
- Merge newer emoji glyphs from Noto Emoji into the Twemoji font so Unicode 15+ emoji such as 🩷 🩵 🩶 🪿 🫎 render; old emoji keep their COLRv0 color layers.
- Add DejaVu font packages to the distro dependency lists and bump the font profile to v5.

## 0.7.1 — 2026-12-28

- Verify the Nix-built native shims with an ASCII marker instead of searching for the UTF-16 Windows environment variable names. This fixes the native file picker, host file manager and URL handlers being skipped during a Nix install (`doctor` now reports `Native integration: File picker / host apps`).

## 0.7.0 — 2026-12-28

- Add Nix flake packaging (`flake.nix`, `default.nix`, `flake.lock`, app, overlay and NixOS module) with prebuilt dwrite, explorer, file-dialog, portal, shadow and Twemoji artifacts, bundled LINE Seed/fontconfig and a Nix Wine Staging runner override. The wrapper uses Nix Mesa/libglvnd on non-NixOS hosts.
- Detect nixGL wrappers (`nixglhost`, `nixGL`, `nixGLNvidia`, `nixGLMesa`, `nixGLIntel`) and add `launch --no-nixgl`; add `line-linux winecfg`.
- Set Wine `InputStyle=root` for host IME input and restore the window of an already-running LINE instance instead of doing nothing.
- Add experimental `line-linux launch --wayland` for native Wine Wayland (clears `DISPLAY`, passes `WAYLAND_DISPLAY`, skips the X11 shadow helper).
- Credit line-desktop-nix's `assets/fonts.conf` in `THIRD_PARTY_NOTICES.md`.

## 0.6.1 — 2026-12-28

- Keep native integration repair incremental: reuse installed native shims and only refresh registry entries, so signed `line_filedlg.dll` and the other Wine DLL signatures are not overwritten and re-signed on every repair.

## 0.6.0 — 2026-12-28

- Port native Linux desktop integration from `Premkub06/line-desktop-nix` (MIT): LINE's Attach / Save As dialogs now use the host file picker through `line_filedlg.dll` and the XDG Desktop Portal FileChooser (`kdialog` / `zenity` fallback), and `explorer.exe` routes Open folder / Open file / URLs to the host file manager and default apps.
- Detect a running `fcitx5` or `IBus` daemon when `XMODIFIERS` is unset and pass the IME module variables to the detached LINE service.
- Add `line-linux repair --native` and report `Native integration:` in `line-linux doctor`. Building the Windows shims needs MinGW-w64 or Zig; the portal helper needs libdbus-1 development headers. If they are missing, install continues without native integration.

## 0.5.1 — 2026-12-28

- Stop leaving a `photo.jpg:Zone.Identifier` file next to every photo, video or file downloaded from a chat. The helper's `dwrite.dll` refuses that name inside `LINE.exe`. Files already on disk are not touched.
- Recover the session's XWayland `XAUTHORITY` cookie when the launch environment dropped it, so Wine, the detached LINE service and the shadow helper can open X11 windows instead of failing with `Authorization required`.

## 0.5.0 — 2026-12-26

- Open photos and videos again. LINE's viewer (`LineMediaPlayer.exe`) now uses the C++ runtime LINE ships, because Wine's lacks `__std_smf_cyl_bessel_i` (Wine bug 56999), and runs without Wine's `dcomp.dll`, which left its window white. The incoming-call pop-up (`LineCall.exe`) also runs without `dcomp.dll`.
- Open photos and videos on LINE 26.7. LINE now checks its viewer, call window and updater with a query Wine lacks (Wine bug 61040), and hung up on all of them. The helper's `dwrite.dll` answers it.
- Show LINE only the Noto and Liberation font directories (every host font when Noto Sans or Noto Sans Thai is missing) and drop the host fonts Wine recorded in the prefix. Each photo or video viewer starts much faster because it no longer enumerates every host font. `repair --fonts` rewrites the generated fontconfig file, so keep custom font settings in your own file and point `LINE_FONTCONFIG_FILE` at it.
- When the distro's Noto Sans CJK is installed, map the Windows Chinese, Japanese and Korean font names to it instead of installing Winetricks' 112 MB Source Han Sans, and remove Source Han Sans from existing prefixes.
- Run every helper Wine command with LINE's font set, so repairs no longer record every host font in the prefix.
- Add `--ui-font line-seed` and an install prompt for LINE Seed Sans TH, downloaded from LINE's font site with a pinned SHA-256.
- `repair --fonts` and `update` keep the UI scale chosen with `line-linux scale`.
- Draw color emoji. The helper downloads Twemoji Mozilla from Mozilla's release with a pinned SHA-256, outlines its glyphs with fontTools and builds a small `dwrite.dll` wrapper from source for LINE's processes, because Wine's DirectWrite rejects the order in which LINE's Qt reads color layers. This replaces `assets/fonts/NotoEmoji-Regular.ttf`, which was base64 text rather than a font, and removes that file from existing prefixes. `repair --fonts` now signs the new DLL, and `update` installs emoji before signing.
- Install the desktop launcher after LINE, so it uses LINE's icon.
- Fail signature verification when a critical Wine DLL is missing or unsigned, checking against the helper's own certificate, and name the file.
- Skip the optional `mesa-utils` package when no privilege tool is available, instead of aborting the install.

## 0.4.0 — 2026-12-09

- Replace the Proton-derived runtime with pinned Wine Staging 11.23 amd64-wow64.
- Drop Proton/Steam window-class matching; target Wine LINE only (`line.exe`, `linelauncher.exe`).
- Sync the KDE light/dark preference into the Wine prefix so LINE's "System setting" display mode follows the desktop.
- Launch LINE in a detached systemd user unit so Wine child processes survive after the desktop launcher exits.
- Hide the bitmap-only Noto Color Emoji font from Wine with a dedicated fontconfig file to avoid a LINE/Qt crash.
- Harden Wine prefix process detection used by the scoped quit command.
- Add XWayland + WineD3D/OpenGL configuration and graphics diagnostics.
- Back up and verify an existing LINE prefix before runtime migration; attempt rollback if wineboot fails.
- Add component repair modes for fonts, graphics and compatibility signatures.
- Preserve CachyOS zlib-ng-compat handling, UI scaling, emoji, shadow-fix and KDE integration.
- Preserve the LINE Wine prefix and user data when uninstalling the helper.

## 0.3.0 — 2026-12-08

- Make the one-command bootstrap the primary installation path.
- Run a post-install health check and launch LINE automatically after a successful interactive installation.
- Add `--no-launch` for setup-only and scripted workflows.
- Preserve the existing Wine profile, UI scaling, emoji, XWayland shadow-fix and KDE integration from the current main branch.

## 0.2.1 — 2026-08-23

- Fix CI ShellCheck annotations in the new logic test.
- No compatibility-profile change from 0.2.0.

## 0.2.0 — 2026-08-23

- Add operation locking to prevent concurrent install/update/repair corruption.
- Make DLL signing and CJK font repair incremental for much faster repeated repairs.
- Add helper and detected LINE versions to `doctor`.
- Add Liberation Sans as a metric-compatible Arial fallback while keeping Noto Sans/Thai for UI glyph coverage.
- Expand build dependencies for local `osslsigncode` compilation across distro families.
- Add optional one-command GitHub source bootstrap; LINE binaries are still fetched only from LINE's official CDN.
- Preserve the no-bundled-binaries/private-key CI policy.

## 0.1.1 — 2026-08-23

- Fix ShellCheck/CI issues in the initial release.
- Improve distro-family detection and desktop-cache handling.
- Confirm full rendered LINE UI in the CachyOS KDE/Wayland smoke test.
- Strengthen signature verification by checking Authenticode digest equality.

## 0.1.0 — 2026-08-23

- Initial public release.
- Automatic setup path for Arch, Debian/Ubuntu, Fedora and openSUSE families.
- Pinned Kron4ek Wine Proton 11.0-1 with SHA-256 verification.
- Isolated Wine prefix and CJK font setup.
- Local self-signed Wine DLL compatibility-signature workaround.
- LINE bootstrap fetched directly from the official LINE CDN at runtime.
- `install`, `launch`, `update`, `repair`, `doctor` and `uninstall` commands.
- KDE/GNOME desktop launcher integration.
- CI guard preventing bundled Windows/LINE binaries and private signing material.
- End-to-end tested on CachyOS KDE/Wayland (XWayland path) with LINE 26.4.2.3957.
