{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  runCommand,
  pkgsCross,
  pkg-config,
  libxcb,
  python3,
  unzip,
  util-linux,
  writeText,
  writeShellApplication,
  wineWow64Packages,
  winetricks,
  curl,
  coreutils,
  findutils,
  gnused,
  gnugrep,
  gawk,
  fontconfig,
  openssl,
  osslsigncode,
  zenity,
  kdePackages,
  xdg-utils,
  dbus,
  mesa,
  libglvnd,
  tlwg,
  sarabun-font,
  noto-fonts,
  noto-fonts-monochrome-emoji,
  ibm-plex,
  liberation_ttf,
  dejavu_fonts,
  cabextract,
  p7zip,
  gnutar,
  xz,
  gzip,
  bzip2,
  glibc,
  bash,
}:
let
  mingwCc = pkgsCross.mingw-msvcrt-x86_64.buildPackages.gcc;

  renderTemplate =
    path: vars:
    builtins.replaceStrings
      (map (k: "@${k}@") (builtins.attrNames vars))
      (map builtins.toString (builtins.attrValues vars))
      (builtins.readFile path);

  src = lib.cleanSource ./.;

  # KWin/Wine multi-monitor fixes:
  # - ptmaxposition: Wine computes ptMaxPosition relative to the primary monitor
  #   (backport of edemir206/wine-kwin-multimonitor-fix patch 0001).
  # - window-placement: Wine 11.23 converts SetWindowPlacement work-area
  #   coordinates using the wrong monitor and turns the unset (-1,-1) maximized
  #   position into (0,0), moving LINE to the primary monitor after maximizing.
  # - kwin-drag: rebased patches 0002-0004 from the same project, for KWin
  #   dropping configure/state requests and interactive move/resize edge cases.
  winePatched = wineWow64Packages.stagingFull.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ./patches/wine-11.23-ptmaxposition.patch
      ./patches/wine-11.23-window-placement.patch
      ./patches/wine-11.23-kwin-drag.patch
    ];
  });

  # Same Windows shims the helper builds at runtime, built once in Nix.
  dwriteShim = runCommand "line-linux-helper-dwrite-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -shared -s -O2 -mcx16 -Wall -Wextra -Werror \
      -o "$out/dwrite.dll" \
      ${./src/dwrite-colorfix.c} \
      ${./src/image-mapping.c} \
      ${./src/zone-identifier.c} \
      ${./src/ntdll-hook.c}
  '';

  explorerShim = runCommand "line-linux-helper-explorer-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -municode -Wl,--subsystem,windows -s -O2 -Wall -Wextra -Werror \
      -o "$out/explorer.exe" \
      ${./src/explorer-xdg.c} \
      -lshell32
  '';

  fileDialogShim = runCommand "line-linux-helper-file-dialog-shim" { nativeBuildInputs = [ mingwCc ]; } ''
    mkdir -p "$out"
    x86_64-w64-mingw32-gcc -shared -s -O2 -Wall -Wextra -Werror \
      -o "$out/line_filedlg.dll" \
      ${./src/file-dialog.c} \
      -lole32 -lshell32 -luuid
  '';

  shadowFix = runCommand "line-linux-helper-shadow-fix" {
    nativeBuildInputs = [ stdenv.cc pkg-config ];
    buildInputs = [ libxcb ];
  } ''
    mkdir -p "$out/bin"
    $CC -O2 -Wall -Wextra ${./src/line-shadow-fix.c} \
      $(pkg-config --cflags --libs xcb) \
      -o "$out/bin/line-shadow-fix"
  '';

  portalFileDialog = runCommand "line-linux-helper-portal-file-dialog" {
    nativeBuildInputs = [ stdenv.cc pkg-config ];
    buildInputs = [ dbus ];
  } ''
    mkdir -p "$out/bin"
    $CC -O2 -Wall -Wextra ${./src/portal-file-dialog.c} \
      $(pkg-config --cflags --libs dbus-1) \
      -o "$out/bin/line-portal-file-dialog"
  '';

  twemojiRaw = fetchurl {
    url = "https://github.com/mozilla/twemoji-colr/releases/download/v0.7.0/Twemoji.Mozilla.ttf";
    sha256 = "6d90152ee0d29e82fe2a87793af5aa4b7ad13e6538360889e141e81ed299ee8e";
  };

  twemojiOutlined = runCommand "line-linux-helper-twemoji-outlined" {
    nativeBuildInputs = [ (python3.withPackages (ps: [ ps.fonttools ])) ];
  } ''
    mkdir -p "$out"
    python3 ${./src/twemoji-outline-patch.py} ${twemojiRaw} "$out/Twemoji.Mozilla.ttf"
    python3 ${./src/emoji-merge-patch.py} "$out/Twemoji.Mozilla.ttf" \
      ${noto-fonts-monochrome-emoji}/share/fonts/noto/NotoEmoji.ttf "$out/Twemoji.Mozilla.merged.ttf"
    mv "$out/Twemoji.Mozilla.merged.ttf" "$out/Twemoji.Mozilla.ttf"
  '';

  fallbackFont = runCommand "line-linux-helper-fallback-font" {
    nativeBuildInputs = [ (python3.withPackages (ps: [ ps.fonttools ])) ];
  } ''
    mkdir -p "$out"
    python3 ${./src/font-fallback-patch.py} \
      ${dejavu_fonts}/share/fonts/truetype/DejaVuSans.ttf \
      "$out/LineFallback.ttf" \
      $(find ${noto-fonts}/share/fonts/noto -maxdepth 1 -type f \( \
        -name 'NotoSansJavanese.ttf' -o -name 'NotoSerifTibetan.ttf' -o -name 'NotoSansMyanmar.ttf' \
        -o -name 'NotoSansLao.ttf' -o -name 'NotoSansKhmer.ttf' -o -name 'NotoSansBalinese.ttf' \
        -o -name 'NotoSansTaiTham.ttf' -o -name 'NotoSansCham.ttf' -o -name 'NotoSansKayahLi.ttf' \
        -o -name 'NotoSansSundanese.ttf' \) | sort)
  '';

  lineSeedSansThZip = fetchurl {
    url = "https://seed.line.me/src/images/fonts/LINE_Seed_Sans_TH.zip";
    sha256 = "9ec666c8b0a325bb24c749cc17bee8dd76ab718a5ca78f8a22930d3d4a60778d";
  };

  lineSeedSansTh = runCommand "line-linux-helper-line-seed-sans-th" { nativeBuildInputs = [ unzip ]; } ''
    mkdir -p "$out/share/fonts/truetype"
    unzip -q -j ${lineSeedSansThZip} 'LINE_Seed_Sans_TH_V1.003/Desktop/TTF/*.ttf' \
      -d "$out/share/fonts/truetype"
  '';

  lineFontConfig = writeText "line-linux-helper-fonts.conf" (
    renderTemplate ./assets/fonts.conf {
      inherit lineSeedSansTh tlwg;
      sarabunFont = sarabun-font;
      notoFonts = noto-fonts;
      ibmPlex = ibm-plex;
      liberationTtf = liberation_ttf;
    }
  );

  runtimeDeps = [
    winePatched
    winetricks
    cabextract
    unzip
    p7zip
    curl
    openssl
    osslsigncode
    gnutar
    xz
    gzip
    bzip2
    coreutils
    findutils
    gnused
    gnugrep
    gawk
    util-linux
    fontconfig
    dbus
    xdg-utils
    zenity
    kdePackages.kdialog
    bash
    (lib.getBin glibc)
  ];

  lineWrapper = writeShellApplication {
    name = "line-linux";
    text = ''
      export PATH="${lib.makeBinPath runtimeDeps}:$PATH"
      export LINE_HELPER_RUNNER_DIR="${winePatched}"
      export LINE_HELPER_NO_PACKAGES=1
      export LINE_FONTCONFIG_FILE="${lineFontConfig}"
      export FONTCONFIG_FILE="${lineFontConfig}"
      export LINE_HELPER_EMOJI_FONT="${twemojiOutlined}/Twemoji.Mozilla.ttf"
      export LINE_HELPER_FALLBACK_FONT="${fallbackFont}/LineFallback.ttf"
      export LINE_HELPER_DWRITE_SHIM="${dwriteShim}/dwrite.dll"
      export LINE_HELPER_EXPLORER_SHIM="${explorerShim}/explorer.exe"
      export LINE_HELPER_FILE_DIALOG_SHIM="${fileDialogShim}/line_filedlg.dll"
      export LINE_HELPER_PORTAL_FILE_DIALOG="${portalFileDialog}/bin/line-portal-file-dialog"
      export LINE_HELPER_SHADOW_FIX_BIN="${shadowFix}/bin/line-shadow-fix"
      export LINE_HELPER_NIX_MESA="${mesa}"
      export LINE_HELPER_NIX_LIBGLVND="${libglvnd}"
      if [[ -d "$HOME/.nix-profile/bin" && ":$PATH:" != *":$HOME/.nix-profile/bin:"* ]]; then
        export PATH="$HOME/.nix-profile/bin:$PATH"
      fi
      LINE_HELPER_BIN=$(command -v -- "$0" 2>/dev/null || printf '%s' "$0")
      export LINE_HELPER_BIN
      exec ${src}/bin/line-linux "$@"
    '';
  };
in
stdenvNoCC.mkDerivation {
  pname = "line-linux-helper";
  version = "0.8.1";

  src = src;
  dontBuild = true;

  installPhase = ''
    mkdir -p $out/bin
    cp ${lineWrapper}/bin/line-linux $out/bin/line-linux
  '';

  meta = with lib; {
    description = "Community compatibility setup for running the official Windows LINE on Linux with Wine";
    homepage = "https://github.com/Namnarak/line-linux-helper";
    license = licenses.mit;
    mainProgram = "line-linux";
    platforms = [ "x86_64-linux" ];
  };
}
