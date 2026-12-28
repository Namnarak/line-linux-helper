#!/usr/bin/env bash

# Color emoji for LINE under Wine 11.23. LINE's Qt draws emoji as DirectWrite
# color glyph runs of "Segoe UI Emoji", and three gaps stop that:
#   - Wine and LINE's Qt cannot draw the COLRv1 Noto Color Emoji that distros
#     ship, so Twemoji Mozilla, a COLRv0 color font, stands in for Segoe UI Emoji.
#   - Qt measures a base glyph before it looks at color layers and drops empty
#     ones. Twemoji's base glyphs are empty, so src/twemoji-outline-patch.py gives
#     each one an outline made of its own layers.
#   - Qt asks the color run enumerator for its current run before the first
#     MoveNext, and Wine answers E_NOT_VALID_STATE, so every emoji came out blank.
#     src/dwrite-colorfix.c is a dwrite.dll shim that starts the enumerator in
#     that case and forwards everything else to a copy of the runner's own
#     dwrite.dll named dwrite_real.dll.
# The three are installed together or not at all. The patched font without the
# shim draws black-and-white emoji.
#
# The shim also carries src/image-mapping.c. LINE 26.7 asks Windows whether its
# photo viewer runs from the expected file, Wine cannot answer (Wine bug 61040),
# and without an answer LINE refuses the viewer. src/zone-identifier.c refuses the
# "photo.jpg:Zone.Identifier" files LINE writes next to downloads. Both patch ntdll
# through src/ntdll-hook.c.
EMOJI_FONT=Twemoji.Mozilla.ttf
DWRITE_SHIM_MARKER='line-linux-helper-dwrite-colorfix'
DWRITE_SHIM_APPS=(LINE.exe LineMediaPlayer.exe LineCall.exe)
DWRITE_SHIM_SOURCES=(src/dwrite-colorfix.c src/image-mapping.c src/zone-identifier.c src/ntdll-hook.c)

# Runs Python with fontTools: the host python3 when it has the module, else the
# pinned fontTools wheel through uv. -I keeps the current directory off sys.path.
fonttools_python() {
  local wheel="$CACHE_HOME/${FONTTOOLS_WHEEL_URL##*/}"
  if python3 -I -c 'import fontTools' >/dev/null 2>&1; then
    python3 -I "$@"
  elif command -v uvx >/dev/null 2>&1; then
    fetch_verified 'the fontTools wheel' "$FONTTOOLS_WHEEL_URL" "$FONTTOOLS_WHEEL_SHA256" "$wheel" || return 1
    uvx --from "$wheel" python -I "$@"
  else
    return 127
  fi
}

# Compiles for 64-bit Windows with MinGW-w64, Zig, or the pinned Zig wheel through uv.
windows_cc() {
  local wheel="$CACHE_HOME/${ZIGLANG_WHEEL_URL##*/}"
  if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    x86_64-w64-mingw32-gcc "$@"
  elif command -v zig >/dev/null 2>&1; then
    zig cc -target x86_64-windows-gnu "$@"
  elif command -v uvx >/dev/null 2>&1; then
    fetch_verified 'the Zig wheel' "$ZIGLANG_WHEEL_URL" "$ZIGLANG_WHEEL_SHA256" "$wheel" || return 1
    uvx --from "$wheel" python -I -m ziglang cc -target x86_64-windows-gnu "$@"
  else
    return 127
  fi
}

# Prints the path of Twemoji Mozilla with outlined base glyphs.
prepare_emoji_font() {
  if [[ -n ${LINE_HELPER_EMOJI_FONT:-} && -r ${LINE_HELPER_EMOJI_FONT} ]]; then
    printf '%s' "$LINE_HELPER_EMOJI_FONT"
    return 0
  fi
  local src="$CACHE_HOME/Twemoji.Mozilla-$TWEMOJI_VERSION.ttf"
  local outlined="$CACHE_HOME/Twemoji.Mozilla-$TWEMOJI_VERSION-outlined.ttf"
  local noto="$CACHE_HOME/NotoEmoji-$NOTO_EMOJI_VERSION.ttf"
  local merged="$CACHE_HOME/Twemoji.Mozilla-$TWEMOJI_VERSION-merged-$NOTO_EMOJI_VERSION.ttf"
  local outline_script="$ROOT_DIR/src/twemoji-outline-patch.py"
  local merge_script="$ROOT_DIR/src/emoji-merge-patch.py"
  fetch_verified "Twemoji Mozilla $TWEMOJI_VERSION" "$TWEMOJI_URL" "$TWEMOJI_SHA256" "$src" || return 1
  if [[ ! -s "$outlined" || "$outlined" -ot "$outline_script" ]]; then
    fonttools_python "$outline_script" "$src" "$outlined.part" >&2 || { rm -f "$outlined.part"; return 1; }
    mv -f "$outlined.part" "$outlined"
  fi
  if [[ ! -s "$merged" || "$merged" -ot "$merge_script" ]]; then
    if fetch_verified "Noto Emoji $NOTO_EMOJI_VERSION" "$NOTO_EMOJI_URL" "$NOTO_EMOJI_SHA256" "$noto" 2>/dev/null \
        && fonttools_python "$merge_script" "$outlined" "$noto" "$merged.part" >&2; then
      mv -f "$merged.part" "$merged"
    else
      rm -f "$merged.part"
      warn "Noto Emoji could not be merged; newer emoji may show as boxes"
      printf '%s' "$outlined"
      return 0
    fi
  fi
  printf '%s' "$merged"
}

# Prints a hash of the shim's sources. It fails when one is missing.
dwrite_shim_sum() {
  local sums
  sums=$(cd "$ROOT_DIR" && sha256sum "${DWRITE_SHIM_SOURCES[@]}") || return 1
  sha256sum <<<"$sums" | cut -c1-16
}

# Prints the path of the dwrite.dll shim. The cached DLL is named after its
# sources, because file dates from an archive or checkout do not show which is newer.
# -mcx16 allows the 16-byte atomic write in ntdll-hook.c.
build_dwrite_shim() {
  if [[ -n ${LINE_HELPER_DWRITE_SHIM:-} && -r ${LINE_HELPER_DWRITE_SHIM} ]]; then
    printf '%s' "$LINE_HELPER_DWRITE_SHIM"
    return 0
  fi
  local out sum tmp source sources=()
  sum=$(dwrite_shim_sum) || return 1
  out="$CACHE_HOME/dwrite-shim-$sum.dll"
  if [[ ! -s "$out" ]]; then
    for source in "${DWRITE_SHIM_SOURCES[@]}"; do sources+=("$ROOT_DIR/$source"); done
    tmp=$(mktemp -d "$CACHE_HOME/dwrite-build.XXXXXX") || return 1
    if ! windows_cc -shared -s -O2 -mcx16 -o "$tmp/dwrite.dll" "${sources[@]}" >&2 || ! mv -f "$tmp/dwrite.dll" "$out"; then
      rm -rf "$tmp"
      return 1
    fi
    rm -rf "$tmp"
    find "$CACHE_HOME" -maxdepth 1 -name 'dwrite-*.dll' ! -name "${out##*/}" -delete
  fi
  printf '%s' "$out"
}

# Copies the runner's dwrite.dll to system32\dwrite_real.dll once per runner.
# It calls into the runner's dwrite.so, so it must come from the same runner.
# Wine never replaces the shim itself: it only updates system32 files that carry
# its own builtin marker.
refresh_dwrite_real() {
  local builtin="$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows/dwrite.dll"
  local real="$PREFIX/drive_c/windows/system32/dwrite_real.dll"
  local marker="$PREFIX/.line-linux-dwrite-real-$RUNNER_NAME"
  [[ -f "$marker" && -f "$real" ]] && return 0
  [[ -f "$builtin" ]] || return 1
  install -m 0644 "$builtin" "$real" || return 1
  rm -f "$PREFIX"/.line-linux-dwrite-real-*
  touch "$marker"
}

# Names the runner, the font and all sources, so a change to any of them
# installs emoji again.
emoji_stamp_path() {
  local shim outline_patch merge_patch sum
  shim=$(dwrite_shim_sum) || return 1
  outline_patch=$(sha256sum < "$ROOT_DIR/src/twemoji-outline-patch.py") || return 1
  merge_patch=$(sha256sum < "$ROOT_DIR/src/emoji-merge-patch.py") || return 1
  sum=$(printf '%s %s %s %s %s %s %s' "$shim" "$outline_patch" "$merge_patch" "$RUNNER_NAME" "$TWEMOJI_SHA256" "$NOTO_EMOJI_SHA256" "$NOTO_EMOJI_VERSION" | sha256sum)
  printf '%s/.line-linux-emoji-%s' "$PREFIX" "${sum:0:16}"
}

emoji_status() {
  local sys32="$PREFIX/drive_c/windows/system32"
  [[ -f "$(emoji_stamp_path)" && -f "$sys32/dwrite_real.dll" && -f "$PREFIX/drive_c/windows/Fonts/$EMOJI_FONT" ]] \
    && grep -aqF "$DWRITE_SHIM_MARKER" "$sys32/dwrite.dll"
}

# Prints the .reg lines that register the font, map Segoe UI Emoji to it and
# load the shim in LINE's processes only.
emoji_registry_reg() {
  local app
  printf '%s\n' '[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts]' \
    "\"Twemoji Mozilla (TrueType)\"=\"$EMOJI_FONT\"" '' \
    '[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]' '"Segoe UI Emoji"="Twemoji Mozilla"'
  for app in "${DWRITE_SHIM_APPS[@]}"; do
    printf '%s\n' '' "[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\$app\\DllOverrides]" '"dwrite"="native,builtin"'
  done
}

# The new DLLs must be signed by sign_wine_dlls before LINE starts.
install_emoji() {
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would install color emoji: Twemoji Mozilla and a dwrite.dll shim built from src/dwrite-colorfix.c"
    return 0
  fi
  # shellcheck disable=SC2034 # read by wine_env and import_registry
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env
  local sys32="$PREFIX/drive_c/windows/system32" stamp_before_build font shim
  # Releases up to 0.4.0 copied a text file named NotoEmoji-Regular.ttf here.
  rm -f "$PREFIX/drive_c/windows/Fonts/NotoEmoji-Regular.ttf"
  # A shim from an earlier run must forward to this runner's dwrite.dll, even
  # when nothing below can be built.
  if grep -aq 'dwrite-colorfix' "$sys32/dwrite.dll" 2>/dev/null && ! refresh_dwrite_real; then
    warn "The Wine runner has no dwrite.dll for the color emoji shim to forward to"
  fi
  if emoji_status; then
    info "Color emoji are already installed"
    return 0
  fi

  if ! stamp_before_build=$(emoji_stamp_path) || ! font=$(prepare_emoji_font) || ! shim=$(build_dwrite_shim); then
    warn "Color emoji and the photo viewer fix for LINE 26.7 were not installed. They need python3 with fontTools and a MinGW-w64 or Zig compiler, or uv to fetch both."
    return 0
  fi
  refresh_dwrite_real || { warn "Color emoji were not installed: the Wine runner has no dwrite.dll to wrap"; return 0; }
  install -m 0644 "$shim" "$sys32/dwrite.dll"
  install -m 0644 "$font" "$PREFIX/drive_c/windows/Fonts/$EMOJI_FONT"
  emoji_registry_reg | import_registry || { warn "Could not register the color emoji font"; return 0; }
  rm -f "$PREFIX"/.line-linux-emoji-*
  touch "$stamp_before_build"
  log "Color emoji installed (Twemoji Mozilla)"
}
