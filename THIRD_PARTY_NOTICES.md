# Third-party notices

## line-desktop-nix

Parts of the native Linux desktop integration were ported from
[Premkub06/line-desktop-nix](https://github.com/Premkub06/line-desktop-nix)
under the MIT License:

- `src/explorer-xdg.c`
- `src/file-dialog.c`
- `src/portal-file-dialog.c`
- `bin/line-xdg-open.sh`
- `bin/line-file-dialog.sh`
- `assets/fonts.conf` (adapted with Nix font paths)

The XAUTHORITY recovery logic was also adapted from the same project.

## Wine KWin multi-monitor patch

`patches/wine-11.23-ptmaxposition.patch` and `patches/wine-11.23-kwin-drag.patch` are adapted from
[edemir206/wine-kwin-multimonitor-fix](https://github.com/edemir206/wine-kwin-multimonitor-fix),
and `patches/wine-11.23-window-placement.patch` is a Wine 11.23 fix for the same multi-monitor behavior.
These patches are licensed under the GNU Lesser General Public License 2.1 or later, like Wine.

## Fonts and font patches

The emoji merge step uses Noto Emoji (Copyright Google LLC, SIL Open Font License 1.1) from Google Fonts and the `LINE Symbols Fallback` builder uses DejaVu Sans (Bitstream Vera/Arev licenses) plus Noto script fonts (SIL Open Font License 1.1). No font files are stored in this repository; they are downloaded or taken from the host/Nix store when the helper builds its fonts.

```text
MIT License

Copyright (c) 2026 line-desktop-nix Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
