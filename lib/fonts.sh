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

WINE_FONT_KEYS=(
  'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
  'HKLM\Software\Microsoft\Windows\CurrentVersion\Fonts'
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
  printf '%s\n' '' '[HKEY_CURRENT_USER\Software\Wine\X11 Driver]' \
    '"ClientSideAntiAliasWithCore"="Y"' '"ClientSideAntiAliasWithRender"="Y"'
}

apply_font_profile() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env

  local family latin_ui='Noto Sans' metric_sans='Noto Sans' thai_ui='Noto Sans'
  log "Applying LINE font rendering profile (Noto fallback, RGB smoothing)"
  apply_cjk_profile
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would configure RGB font smoothing, Wine font replacements and LINE's reduced font set"
    return 0
  fi

  ensure_line_fontconfig rewrite || true

  # Wine-specific replacements apply only when the requested Windows family is
  # missing. Host fonts are resolved through fontconfig.
  if command -v fc-match >/dev/null 2>&1; then
    family=$(fc-match -f '%{family}' 'Liberation Sans' 2>/dev/null | head -1 || true)
    [[ "$family" == *'Liberation Sans'* ]] && metric_sans='Liberation Sans'
    family=$(fc-match -f '%{family}' 'Noto Sans Thai' 2>/dev/null | head -1 || true)
    [[ "$family" == *'Noto Sans Thai'* ]] && thai_ui='Noto Sans Thai'
  fi
  info "Font families: UI=$latin_ui, Thai UI=$thai_ui, metric-sans=$metric_sans"
  font_profile_reg "$latin_ui" "$thai_ui" "$latin_ui" "$metric_sans" | import_registry \
    || die "Could not write the font profile into the Wine registry"

  reset_wine_font_cache
  touch "$PREFIX/.line-linux-font-profile-$FONT_PROFILE_VERSION"
  log "Font profile applied"
}

font_profile_status() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" && -f "$PREFIX/system.reg" ]] || return 1
  [[ -f "$PREFIX/.line-linux-font-profile-$FONT_PROFILE_VERSION" ]] || return 1
  wine_env

  local wine="$RUNNER_BIN/wine" type gamma
  type=$(WINEPREFIX="$PREFIX" "$wine" reg query 'HKCU\Control Panel\Desktop' /v FontSmoothingType 2>/dev/null | awk '/FontSmoothingType/{print $NF}' | tr -d '\r' | tail -1)
  gamma=$(WINEPREFIX="$PREFIX" "$wine" reg query 'HKCU\Control Panel\Desktop' /v FontSmoothingGamma 2>/dev/null | awk '/FontSmoothingGamma/{print $NF}' | tr -d '\r' | tail -1)

  [[ "$type" == 0x2 && "$gamma" == 0x578 ]]
}
