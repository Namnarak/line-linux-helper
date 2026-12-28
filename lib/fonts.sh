#!/usr/bin/env bash

# LINE starts a new viewer process for every photo, and its Qt enumerates every
# font Wine can see before it draws (measured on Fedora 45: 593 families and
# 7,100 faces cost 3.2 s of a 4.0 s viewer open). Wine 11.23 reads each
# fontconfig <dir> cache directly and ignores <rejectfont>, so the only way to
# shrink LINE's font set is to list just the directories that hold the families
# this profile maps Windows fonts to.
LINE_FONT_FAMILY_REGEX='^(Noto Sans|Liberation (Sans|Serif|Mono))( |$)'
LINE_FONTCONFIG_MARKER='line-linux-helper font set 2'

# The Windows CJK names that Winetricks' fakechinese, fakejapanese and fakekorean
# map to Source Han Sans, with the host Noto Sans CJK region that replaces each.
LINE_CJK_ALIASES=(
  'Dengxian|SC' 'FangSong|SC' 'KaiTi|SC' 'Microsoft YaHei|SC' 'Microsoft YaHei UI|SC'
  'NSimSun|SC' 'SimHei|SC' 'SimKai|SC' 'SimSun|SC' 'SimSun-ExtB|SC'
  'DFKai-SB|TC' 'Microsoft JhengHei|TC' 'Microsoft JhengHei UI|TC' 'MingLiU|TC'
  'PMingLiU|TC' 'MingLiU-ExtB|TC' 'PMingLiU-ExtB|TC'
  'Meiryo|JP' 'Meiryo UI|JP' 'MS Gothic|JP' 'MS PGothic|JP' 'MS Mincho|JP' 'MS PMincho|JP'
  'MS UI Gothic|JP' 'UD Digi KyoKasho N-R|JP' 'UD Digi KyoKasho NK-R|JP'
  'UD Digi KyoKasho NP-R|JP' 'Yu Gothic|JP' 'Yu Gothic UI|JP' 'Yu Mincho|JP'
  'メイリオ|JP' 'ＭＳ ゴシック|JP' 'ＭＳ Ｐゴシック|JP' 'ＭＳ 明朝|JP' 'ＭＳ Ｐ明朝|JP'
  'Batang|KR' 'BatangChe|KR' 'Dotum|KR' 'DotumChe|KR' 'Gulim|KR' 'GulimChe|KR'
  'Gungsuh|KR' 'GungsuhChe|KR' 'Malgun Gothic|KR'
  '바탕|KR' '바탕체|KR' '돋움|KR' '돋움체|KR' '굴림|KR' '굴림체|KR' '맑은 고딕|KR'
)

# LINE Seed Sans TH files inside LINE's official archive, with the family name
# each one registers.
LINE_SEED_TH_FONTS=(
  'LINESeedSansTH_Rg.ttf|LINE Seed Sans TH'
  'LINESeedSansTH_Bd.ttf|LINE Seed Sans TH Bold'
  'LINESeedSansTH_XBd.ttf|LINE Seed Sans TH ExtraBold'
  'LINESeedSansTH_He.ttf|LINE Seed Sans TH Heavy'
  'LINESeedSansTH_Th.ttf|LINE Seed Sans TH Thin'
)

WINE_FONT_KEYS=(
  'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
  'HKLM\Software\Microsoft\Windows\CurrentVersion\Fonts'
)

FALLBACK_FONT='LineFallback.ttf'
FALLBACK_FAMILY='LINE Symbols Fallback'
FALLBACK_SCRIPT_FAMILIES=(
  'Noto Sans Javanese' 'Noto Serif Tibetan' 'Noto Sans Myanmar' 'Noto Sans Lao'
  'Noto Sans Khmer' 'Noto Sans Balinese' 'Noto Sans Tai Tham' 'Noto Sans Cham'
  'Noto Sans Kayah Li' 'Noto Sans Sundanese'
)

line_fontconfig_path() { printf '%s/fontconfig-no-noto-color-emoji.conf' "$APP_HOME"; }

# True when the host (not LINE's font set) has a font of family $1.
host_has_family() {
  [[ -n $(env -u FONTCONFIG_FILE fc-list ":family=$1" family 2>/dev/null) ]]
}

# Host directories that hold LINE's fallback families, one per line. Prints
# nothing unless Noto Sans and Noto Sans Thai are installed, because without
# them LINE needs the host's other fonts for Latin and Thai text.
line_font_dirs() {
  command -v fc-list >/dev/null 2>&1 || return 1
  if ! host_has_family 'Noto Sans' || ! host_has_family 'Noto Sans Thai'; then
    return 0
  fi
  env -u FONTCONFIG_FILE fc-list -f '%{family[0]}\t%{file}\n' 2>/dev/null \
    | awk -F'\t' -v re="$LINE_FONT_FAMILY_REGEX" '$1 ~ re { sub(/\/[^\/]*$/, "", $2); print $2 }' \
    | sort -u
}

# Writes LINE's fontconfig file when it is missing, was written by an older
# helper, or $1 is "rewrite" (repair, to pick up fonts installed since). Without
# Noto fonts it falls back to every host font. LINE_FONTCONFIG_FILE keeps a
# custom file instead.
# Wine's GetOutlineTextMetricsW returns invalid name offsets for bitmap-only
# fonts such as Noto Color Emoji, which can crash LINE's Qt, so that family is
# rejected as well for fontconfig readers that honour <rejectfont>.
ensure_line_fontconfig() {
  local target tmp dirs dir sources=''
  target=$(line_fontconfig_path)
  if [[ ${1:-} != rewrite ]] && grep -Fq "$LINE_FONTCONFIG_MARKER" "$target" 2>/dev/null; then
    return 0
  fi
  if dirs=$(line_font_dirs) && [[ -n "$dirs" ]]; then
    sources="  <!-- $LINE_FONTCONFIG_MARKER: only the host fonts LINE needs -->"$'\n'
    while IFS= read -r dir; do
      dir=${dir//'&'/'&amp;'}; dir=${dir//'<'/'&lt;'}; dir=${dir//'>'/'&gt;'}
      sources+="  <dir>$dir</dir>"$'\n'
    done <<<"$dirs"
    sources+=$'  <cachedir>/var/cache/fontconfig</cachedir>\n  <cachedir prefix="xdg">fontconfig</cachedir>'
  elif [[ -r /etc/fonts/fonts.conf ]]; then
    sources="  <!-- $LINE_FONTCONFIG_MARKER: every host font, Noto Sans or Noto Sans Thai is missing -->"$'\n'
    sources+='  <include>/etc/fonts/fonts.conf</include>'
  else
    return 1
  fi
  tmp=$(mktemp "$APP_HOME/.fontconfig-line.XXXXXX") || return 1
  if ! printf '%s\n' '<?xml version="1.0"?>' '<!DOCTYPE fontconfig SYSTEM "fonts.dtd">' '<fontconfig>' \
      "$sources" '  <selectfont>' '    <rejectfont>' '      <pattern>' \
      '        <patelt name="family"><string>Noto Color Emoji</string></patelt>' \
      '      </pattern>' '    </rejectfont>' '  </selectfont>' '</fontconfig>' > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 0644 "$tmp"
  mv -f "$tmp" "$target"
}

# Points every Wine process the helper starts at LINE's font set. Wine records
# each font it loads in the prefix registry, so a single Wine start with the
# host's full font set would undo the reduced set. LINE_FONTCONFIG_FILE overrides it.
export_line_fontconfig() {
  [[ ${DRY_RUN:-0} == 1 ]] && return 0
  if [[ -n ${LINE_FONTCONFIG_FILE:-} ]]; then
    [[ -r "$LINE_FONTCONFIG_FILE" ]] || die "LINE_FONTCONFIG_FILE is not readable: $LINE_FONTCONFIG_FILE"
    export FONTCONFIG_FILE="$LINE_FONTCONFIG_FILE"
  elif ensure_line_fontconfig; then
    FONTCONFIG_FILE=$(line_fontconfig_path)
    export FONTCONFIG_FILE
  else
    warn "Fontconfig is unavailable, so Wine sees every host font and the Noto Color Emoji workaround is off"
  fi
}

# reg.exe gets C:\ paths for its files, which resolve the same way whatever
# directory the helper runs from.
registry_temp_file() { mktemp "$PREFIX/drive_c/windows/temp/line-linux-reg.XXXXXX"; }
registry_win_path() { printf 'C:\\windows\\temp\\%s' "${1##*/}"; }

# Imports .reg lines (UTF-8, without the header) from stdin. The file is written
# in UTF-16, so names outside ASCII survive.
import_registry() {
  local file status=0
  file=$(registry_temp_file) || return 1
  { printf '\xff\xfe'; { printf 'Windows Registry Editor Version 5.00\n\n'; cat; } | iconv -f UTF-8 -t UTF-16LE; } > "$file"
  "$RUNNER_BIN/wine" reg import "$(registry_win_path "$file")" >/dev/null 2>&1 || status=1
  rm -f "$file"
  return "$status"
}

# Reads an exported .reg file (UTF-8) on stdin and prints, for each value whose
# data matches the extended regex $1, its key header and a "name"=- deletion.
registry_deletions() {
  local regex=$1 line header='' name data
  local value_re='^("([^"\\]|\\.)*")=(.*)$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    if [[ $line == '['* ]]; then
      header=$line
      continue
    fi
    [[ $line =~ $value_re ]] || continue
    name=${BASH_REMATCH[1]} data=${BASH_REMATCH[3]}
    [[ $data =~ $regex ]] || continue
    if [[ -n "$header" ]]; then
      printf '\n%s\n' "$header"
      header=''
    fi
    printf '%s=-\n' "$name"
  done
}

# Deletes the values of registry key $1 whose exported data matches regex $2.
prune_registry_values() {
  local key=$1 regex=$2 exported deletions=''
  exported=$(registry_temp_file) || return 1
  if "$RUNNER_BIN/wine" reg export "$key" "$(registry_win_path "$exported")" /y >/dev/null 2>&1; then
    deletions=$(iconv -f UTF-16 -t UTF-8 "$exported" | registry_deletions "$regex")
  fi
  rm -f "$exported"
  [[ -z "$deletions" ]] || import_registry <<<"$deletions" || warn "Could not prune registry key: $key"
}

# Wine records every host font it has ever loaded in the prefix registry and
# loads those files again at each start, whatever fontconfig lists. Dropping
# them makes the next start rescan through LINE's font set only.
reset_wine_font_cache() {
  local key
  "$RUNNER_BIN/wine" reg delete 'HKCU\Software\Wine\Fonts\External Fonts' /f >/dev/null 2>&1 || true
  for key in "${WINE_FONT_KEYS[@]}"; do
    prune_registry_values "$key" '^"[Zz]:'
  done
}

host_has_noto_cjk() {
  command -v fc-list >/dev/null 2>&1 || return 1
  local region
  for region in JP KR SC TC; do
    host_has_family "Noto Sans CJK $region" || return 1
  done
}

# With the host's Noto Sans CJK, Winetricks' Source Han Sans (a 112 MB TTC whose
# faces Qt enumerates, each with an @vertical twin) only slows LINE down. Remove it from prefixes that have it and
# point the Windows CJK names at Noto Sans CJK instead.
use_host_cjk_fonts() {
  local row key family region body='[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]'
  rm -f "$PREFIX/drive_c/windows/Fonts/sourcehansans.ttc"
  for key in "${WINE_FONT_KEYS[@]}"; do
    prune_registry_values "$key" '^"sourcehansans\.ttc"$'
  done
  for row in "${LINE_CJK_ALIASES[@]}"; do
    IFS='|' read -r family region <<<"$row"
    body+=$'\n'"\"$family\"=\"Noto Sans CJK $region\""
  done
  import_registry <<<"$body" || warn "Could not point Windows CJK fonts at Noto Sans CJK"
}

# Unifont is the last-resort glyph fallback inside the prefix. CJK comes from the
# host's Noto Sans CJK when it is installed, otherwise from Winetricks' Source
# Han Sans. The marker names the set, so a host change runs Winetricks again.
apply_cjk_profile() {
  local verb=cjkfonts marker
  host_has_noto_cjk && verb=unifont
  marker="$PREFIX/.line-linux-cjk-fonts-$CJK_PROFILE_VERSION-$verb"
  if [[ -f "$marker" ]]; then
    info "CJK fallback profile is already installed"
  else
    run env WINEPREFIX="$PREFIX" WINEARCH=win64 \
      WINE="$RUNNER_BIN/wine" WINESERVER="$RUNNER_BIN/wineserver" \
      winetricks -q "$verb"
    [[ ${DRY_RUN:-0} == 1 ]] || touch "$marker"
  fi
  [[ ${DRY_RUN:-0} == 1 || $verb != unifont ]] || use_host_cjk_fonts
}

is_ui_font() { [[ $1 == noto || $1 == line-seed ]]; }

# UI font for LINE: noto (default) or line-seed. --ui-font (UI_FONT) wins, then
# the choice saved in the prefix.
line_ui_font() {
  local font=${UI_FONT:-} saved="$PREFIX/.line-linux-ui-font"
  if [[ -z "$font" && -f "$saved" ]]; then
    font=$(tr -d '[:space:]' < "$saved")
    is_ui_font "$font" || { warn "Ignoring unknown UI font in $saved: $font"; font=''; }
  fi
  printf '%s' "${font:-noto}"
}

# LINE Seed Sans TH (SIL OFL 1.1) comes from LINE's own font site, is checked
# against the pinned archive hash and is copied into the prefix. The repository
# does not bundle it.
install_line_seed_fonts() {
  local zip="$CACHE_HOME/LINE_Seed_Sans_TH.zip" tmp row file family ok=1
  fetch_verified 'LINE Seed Sans TH' "$LINE_SEED_TH_URL" "$LINE_SEED_TH_SHA256" "$zip" || return 1
  command -v unzip >/dev/null 2>&1 || { warn "unzip is required for LINE Seed Sans TH"; return 1; }
  tmp=$(mktemp -d "$CACHE_HOME/line-seed.XXXXXX") || return 1
  unzip -q -j -o "$zip" "$LINE_SEED_TH_TTF_DIR/*.ttf" -d "$tmp" || ok=0
  for row in "${LINE_SEED_TH_FONTS[@]}"; do
    IFS='|' read -r file family <<<"$row"
    [[ $ok == 1 && -f "$tmp/$file" ]] || { ok=0; break; }
    install -m 0644 "$tmp/$file" "$PREFIX/drive_c/windows/Fonts/$file" || { ok=0; break; }
    "$RUNNER_BIN/wine" reg add 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' \
      /v "$family (TrueType)" /t REG_SZ /d "$file" /f >/dev/null || { ok=0; break; }
  done
  rm -rf "$tmp"
  [[ $ok == 1 ]] || { warn "Could not install LINE Seed Sans TH into the prefix"; return 1; }
}

# Finds a host font file for a family, ignoring LINE's own restricted fontconfig.
host_font_file() {
  command -v fc-match >/dev/null 2>&1 || return 1
  local family=$1 matched file
  matched=$(env -u FONTCONFIG_FILE fc-match -f '%{family[0]}\n%{file}\n' "$family" 2>/dev/null || true)
  file=$(printf '%s\n' "$matched" | sed -n '2p')
  [[ -n $file && -r $file ]] || return 1
  case "$(printf '%s\n' "$matched" | sed -n '1p')" in
    "$family"|"$family "*|"$family,"*) ;;
    *) return 1 ;;
  esac
  printf '%s' "$file"
}

# Builds a broad symbol fallback font from DejaVu Sans plus the Noto script fonts
# DejaVu lacks. Qt asks for "Segoe UI Symbol" for glyphs missing from LINE's UI
# font; one family containing Javanese, Tibetan and the other decorative scripts
# avoids tofu boxes in names and messages. A prebuilt font can be supplied with
# LINE_HELPER_FALLBACK_FONT (used by the Nix package).
prepare_fallback_font() {
  local override=${LINE_HELPER_FALLBACK_FONT:-}
  if [[ -n $override && -r $override ]]; then
    printf '%s' "$override"
    return 0
  fi
  local base='' family file script sum out tmp
  base=$(host_font_file 'DejaVu Sans' || true)
  if [[ -z $base ]]; then
    return 1
  fi
  local -a sources=()
  for family in "${FALLBACK_SCRIPT_FAMILIES[@]}"; do
    if file=$(host_font_file "$family"); then
      sources+=("$file")
    fi
  done
  script="$ROOT_DIR/src/font-fallback-patch.py"
  sum=$(sha256sum "$script" "$base" "${sources[@]}" 2>/dev/null | sha256sum | cut -c1-16) || return 1
  out="$CACHE_HOME/LineFallback-$sum.ttf"
  if [[ ! -s $out ]]; then
    tmp=$(mktemp -d "$CACHE_HOME/fallback-build.XXXXXX") || return 1
    if ! fonttools_python "$script" "$base" "$tmp/LineFallback.ttf" "${sources[@]}" >&2 || ! mv -f "$tmp/LineFallback.ttf" "$out"; then
      rm -rf "$tmp"
      return 1
    fi
    rm -rf "$tmp"
    find "$CACHE_HOME" -maxdepth 1 -name 'LineFallback-*.ttf' ! -name "${out##*/}" -delete
  fi
  printf '%s' "$out"
}

fallback_registry_reg() {
  printf '%s\n' '[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts]' \
    "\"$FALLBACK_FAMILY (TrueType)\"=\"$FALLBACK_FONT\""
}

install_fallback_font() {
  local fallback=''
  if ! fallback=$(prepare_fallback_font); then
    warn "Symbol fallback font could not be built; special characters may show as boxes"
    return 0
  fi
  if ! install -m 0644 "$fallback" "$PREFIX/drive_c/windows/Fonts/$FALLBACK_FONT"; then
    warn "Could not install the symbol fallback font"
    return 0
  fi
  fallback_registry_reg | import_registry || warn "Could not register the symbol fallback font"
}

# Prints the font profile as .reg lines: RGB smoothing equivalent to Winetricks
# fontsmooth=rgb (kept inline so repair does not depend on the verb changing
# between winetricks releases), replacements for missing Windows UI families,
# and Wine's X11 client-side antialiasing for GDI under XWayland. LogPixels (the
# UI scale) belongs to line-linux scale and is left alone.
# Args: Segoe UI family, Leelawadee UI (Thai) family, Latin family, Arial family.
font_profile_reg() {
  local name
  printf '%s\n' '[HKEY_CURRENT_USER\Control Panel\Desktop]' '"FontSmoothing"="2"' \
    '"FontSmoothingType"=dword:00000002' '"FontSmoothingGamma"=dword:00000578' \
    '"FontSmoothingOrientation"=dword:00000001' '' '[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]'
  for name in 'Segoe UI' 'Segoe UI Variable' 'Segoe UI Semibold'; do printf '"%s"="%s"\n' "$name" "$1"; done
  for name in 'Leelawadee UI' 'Leelawadee UI Semilight'; do printf '"%s"="%s"\n' "$name" "$2"; done
  for name in 'Tahoma' 'Arial Unicode MS'; do printf '"%s"="%s"\n' "$name" "$3"; done
  for name in 'Arial' 'Microsoft Sans Serif'; do printf '"%s"="%s"\n' "$name" "$4"; done
  # Qt's fallback for glyphs outside the UI font: symbols, Javanese, Tibetan, etc.
  for name in 'Segoe UI Symbol' 'Segoe UI Historic' 'Javanese Text' 'Microsoft Himalaya'; do
    printf '"%s"="%s"\n' "$name" "$FALLBACK_FAMILY"
  done
  printf '%s\n' '' '[HKEY_CURRENT_USER\Software\Wine\X11 Driver]' \
    '"InputStyle"="root"' '"ClientSideAntiAliasWithCore"="Y"' '"ClientSideAntiAliasWithRender"="Y"'
}

apply_font_profile() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env

  local ui_font family latin_ui='Noto Sans' metric_sans='Noto Sans' thai_ui='Noto Sans'
  ui_font=$(line_ui_font)
  log "Applying LINE font rendering profile (UI font: $ui_font, Noto fallback, RGB smoothing)"
  apply_cjk_profile
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would configure RGB font smoothing, Wine font replacements and LINE's reduced font set"
    return 0
  fi

  ensure_line_fontconfig rewrite || true
  if [[ -n ${UI_FONT:-} ]]; then
    printf '%s\n' "$ui_font" > "$PREFIX/.line-linux-ui-font"
  fi
  if [[ $ui_font == line-seed ]] && ! install_line_seed_fonts; then
    warn "Keeping Noto Sans as the UI font"
    ui_font=noto
  fi

  # Wine-specific replacements apply only when the requested Windows family is
  # missing. Host fonts are resolved through fontconfig.
  if command -v fc-match >/dev/null 2>&1; then
    family=$(fc-match -f '%{family}' 'Liberation Sans' 2>/dev/null | head -1 || true)
    [[ "$family" == *'Liberation Sans'* ]] && metric_sans='Liberation Sans'
    family=$(fc-match -f '%{family}' 'Noto Sans Thai' 2>/dev/null | head -1 || true)
    [[ "$family" == *'Noto Sans Thai'* ]] && thai_ui='Noto Sans Thai'
  fi
  local segoe_ui=$latin_ui leelawadee_ui=$thai_ui
  if [[ $ui_font == line-seed ]]; then
    segoe_ui='LINE Seed Sans TH' leelawadee_ui='LINE Seed Sans TH'
  fi
  info "Font families: UI=$segoe_ui, Thai UI=$leelawadee_ui, metric-sans=$metric_sans"
  install_fallback_font
  font_profile_reg "$segoe_ui" "$leelawadee_ui" "$latin_ui" "$metric_sans" | import_registry \
    || die "Could not write the font profile into the Wine registry"

  reset_wine_font_cache
  touch "$PREFIX/.line-linux-font-profile-$FONT_PROFILE_VERSION"
  log "Font profile applied"
}

font_profile_status() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" && -f "$PREFIX/system.reg" ]] || return 1
  [[ -f "$PREFIX/.line-linux-font-profile-$FONT_PROFILE_VERSION" ]] || return 1
  [[ -f "$PREFIX/drive_c/windows/Fonts/$FALLBACK_FONT" ]] || return 1
  wine_env

  local wine="$RUNNER_BIN/wine" type gamma
  type=$(WINEPREFIX="$PREFIX" "$wine" reg query 'HKCU\Control Panel\Desktop' /v FontSmoothingType 2>/dev/null | awk '/FontSmoothingType/{print $NF}' | tr -d '\r' | tail -1)
  gamma=$(WINEPREFIX="$PREFIX" "$wine" reg query 'HKCU\Control Panel\Desktop' /v FontSmoothingGamma 2>/dev/null | awk '/FontSmoothingGamma/{print $NF}' | tr -d '\r' | tail -1)

  [[ "$type" == 0x2 && "$gamma" == 0x578 ]]
}
