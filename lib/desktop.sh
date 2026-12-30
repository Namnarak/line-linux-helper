#!/usr/bin/env bash

refresh_desktop_database() {
  [[ ${DRY_RUN:-0} == 1 ]] && return 0
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DESKTOP_HOME" >/dev/null 2>&1 || true
  fi
  if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 >/dev/null 2>&1 || true
  fi
}

# Remove only Wine shortcuts created from this helper's dedicated prefix.
# Other Wine prefixes and independent clients (Liney / line-desktop) are kept.
cleanup_legacy_wine_desktop_entries() {
  local entry
  local -a candidates=(
    "$DESKTOP_HOME/wine/LINE.desktop"
    "$DESKTOP_HOME/wine/Programs/LINE/"*.desktop
  )
  LEGACY_WINE_ENTRIES_REMOVED=0

  for entry in "${candidates[@]}"; do
    [[ -f $entry && ! -L $entry ]] || continue
    grep -Fq -- "WINEPREFIX=$PREFIX" "$entry" 2>/dev/null || continue

    if [[ ${DRY_RUN:-0} == 1 ]]; then
      info "Would remove stale Wine LINE shortcut: $entry"
      continue
    fi

    rm -f -- "$entry"
    LEGACY_WINE_ENTRIES_REMOVED=$((LEGACY_WINE_ENTRIES_REMOVED + 1))
    log "Removed stale Wine LINE shortcut: ${entry#"$DESKTOP_HOME"/}"
  done

  if [[ ${DRY_RUN:-0} != 1 && $LEGACY_WINE_ENTRIES_REMOVED -gt 0 ]]; then
    # Remove only empty Wine menu directories; never recurse into user data.
    rmdir "$DESKTOP_HOME/wine/Programs/LINE" \
      "$DESKTOP_HOME/wine/Programs" "$DESKTOP_HOME/wine" 2>/dev/null || true
  fi
}

install_desktop_entry() {
  local icon="$ICON_HOME/line-linux-helper.png"
  local icon_source=''
  icon_source=$(find "$PREFIX/drive_c/users" -type f \
    -path '*/AppData/Local/LINE/bin/current/assets/Square310x310Logo.scale-100.png' -print -quit 2>/dev/null || true)

  run mkdir -p "$DESKTOP_HOME" "$ICON_HOME"
  if [[ -n "$icon_source" ]]; then
    run cp -f "$icon_source" "$icon"
  fi

  local helper_bin="${LINE_HELPER_BIN:-}"
  local desktop="$DESKTOP_HOME/line-linux-helper.desktop"
  if [[ -z $helper_bin ]]; then
    if [[ -x $BIN_HOME/line-linux ]]; then
      helper_bin="$BIN_HOME/line-linux"
    elif command -v line-linux >/dev/null 2>&1; then
      helper_bin=$(command -v line-linux)
    else
      helper_bin="$BIN_HOME/line-linux"
    fi
  fi
  cleanup_legacy_wine_desktop_entries
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would write desktop entry: $desktop"
    return 0
  fi

  cat > "$desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=LINE
GenericName=Instant Messenger
Comment=LINE Desktop via line-linux-helper
Exec=$helper_bin launch
Icon=${icon_source:+$icon}
Terminal=false
Categories=Network;InstantMessaging;Chat;
StartupNotify=true
StartupWMClass=line.exe
X-GNOME-UsesNotifications=true
X-LineLinuxHelper-Managed=true
Actions=Quit;

[Desktop Action Quit]
Name=Quit LINE
Exec=$helper_bin quit
DESKTOP
  if [[ -z "$icon_source" ]]; then
    sed -i 's|^Icon=$|Icon=internet-chat|' "$desktop"
  fi
  chmod 0644 "$desktop"

  refresh_desktop_database
  log "Desktop launcher installed; legacy Wine shortcuts reconciled"
}

# Detect whether the current KDE colour scheme is dark, using the window
# background luminance; fall back to the scheme name when the colour is absent.
kde_scheme_is_dark() {
  local bg=''
  if command -v kreadconfig6 >/dev/null 2>&1; then
    bg=$(kreadconfig6 --file kdeglobals --group 'Colors:Window' --key BackgroundNormal 2>/dev/null || true)
  fi
  if [[ -z $bg && -r ${XDG_CONFIG_HOME:-$HOME/.config}/kdeglobals ]]; then
    bg=$(awk -F= '/^\[Colors:Window\]/{f=1;next} /^\[/{f=0} f && $1=="BackgroundNormal"{gsub(/[[:space:]]/,"",$2);print $2;exit}' "${XDG_CONFIG_HOME:-$HOME/.config}/kdeglobals")
  fi
  if [[ -n $bg ]]; then
    local r g b lum
    IFS=, read -r r g b <<<"$bg"
    if [[ ! $r =~ ^[0-9]+$ || ! $g =~ ^[0-9]+$ || ! $b =~ ^[0-9]+$ ]]; then
      return 1
    fi
    lum=$(( (r * 299 + g * 587 + b * 114) / 1000 ))
    return $(( lum < 128 ? 0 : 1 ))
  fi
  local scheme=''
  if command -v kreadconfig6 >/dev/null 2>&1; then
    scheme=$(kreadconfig6 --file kdeglobals --group General --key ColorScheme 2>/dev/null || true)
  fi
  [[ ${scheme,,} == *dark* ]]
}

# Mirror the KDE light/dark preference into the LINE Wine prefix so LINE's
# "System setting" display mode follows the desktop instead of defaulting to light.
sync_wine_dark_mode() {
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would sync the KDE colour scheme to the LINE Wine prefix"
    return 0
  fi
  case ${XDG_CURRENT_DESKTOP:-} in
    *KDE*) ;;
    *) return 0 ;;
  esac
  [[ -n ${PREFIX:-} && -n ${RUNNER_BIN:-} && -x ${RUNNER_BIN}/wine ]] || return 0
  local light=1 value
  if kde_scheme_is_dark; then
    light=0
  fi
  local key='HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  for value in AppsUseLightTheme SystemUsesLightTheme; do
    env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all \
      "$RUNNER_BIN/wine" reg add "$key" /v "$value" /t REG_DWORD /d "$light" /f >/dev/null 2>&1 \
      || warn "Could not sync $value to the LINE Wine prefix"
  done
}
