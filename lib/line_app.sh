#!/usr/bin/env bash

prepare_graphics_env() {
  validate_runtime_config
  [[ -n ${DISPLAY:-} ]] || die "No X11/XWayland DISPLAY is available. Run LINE from a graphical desktop session."
  # This stable profile uses XWayland; it does not enable native Wine Wayland.
  export XDG_SESSION_TYPE=x11
  unset WAYLAND_DISPLAY || true
  export WINE_D3D_CONFIG="renderer=$WINED3D_RENDERER"
}

# Wine's GetOutlineTextMetricsW currently returns invalid name offsets for
# bitmap-only SFNT fonts such as Noto Color Emoji. Qt then dereferences those
# offsets while converting font names and can crash LINE. Hide only this one
# font from LINE/Wine; do not uninstall or change the desktop's font config.
ensure_line_fontconfig() {
  local target="$APP_HOME/fontconfig-no-noto-color-emoji.conf" tmp
  [[ -s "$target" ]] && return 0
  [[ -r /etc/fonts/fonts.conf ]] || return 1
  tmp=$(mktemp "$APP_HOME/.fontconfig-no-noto-emoji.XXXXXX") || return 1
  if ! cat > "$tmp" <<'FONTCONFIG'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <include>/etc/fonts/fonts.conf</include>
  <selectfont>
    <rejectfont>
      <pattern>
        <patelt name="family"><string>Noto Color Emoji</string></patelt>
      </pattern>
    </rejectfont>
  </selectfont>
</fontconfig>
FONTCONFIG
  then
    rm -f "$tmp"
    return 1
  fi
  chmod 0644 "$tmp"
  mv -f "$tmp" "$target"
}

download_line_installer() {
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would download LINE directly from: $LINE_INSTALLER_URL"
    return 0
  fi
  local out="$CACHE_HOME/LineInst.exe"
  local meta="$CACHE_HOME/LineInst.meta"
  local effective

  log "Downloading LINE bootstrap installer directly from the official LINE CDN"
  effective=$(curl --proto '=https' --tlsv1.2 -fL --retry 3 --connect-timeout 15 \
    -w '%{url_effective}' -o "$out" "$LINE_INSTALLER_URL") || die "Failed to download LINE installer"

  local host=${effective#*://}
  host=${host%%/*}
  host=${host%%:*}
  case "$host" in
    "$LINE_ALLOWED_HOST_SUFFIX"|*."$LINE_ALLOWED_HOST_SUFFIX") ;;
    *) rm -f "$out"; die "LINE download redirected outside the allowed CDN: $effective" ;;
  esac

  [[ "$(head -c 2 "$out" 2>/dev/null)" == 'MZ' ]] || die "Downloaded LINE installer is not a Windows PE executable"
  local size hash
  size=$(stat -c '%s' "$out")
  (( size > 100000 )) || die "Downloaded LINE installer is unexpectedly small ($size bytes)"
  hash=$(sha256_file "$out")
  printf 'url=%s\nsha256=%s\nsize=%s\ndownloaded_at=%s\n' "$effective" "$hash" "$size" "$(date -Is)" > "$meta"
  log "LINE installer downloaded from $host (sha256=$hash)"
}

install_line() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env

  if [[ ${DRY_RUN:-0} == 1 ]]; then
    download_line_installer
    info "Would run the official LINE installer inside: $PREFIX"
    return 0
  fi

  prepare_graphics_env
  [[ -n ${DISPLAY:-} ]] || die "No graphical DISPLAY is available. Run installation from a desktop session."

  download_line_installer
  local installer="$CACHE_HOME/LineInst.exe"
  run cp -f "$installer" "$PREFIX/drive_c/LineInst.exe"

  log "Starting the official LINE installer"
  info "LINE itself is installed/downloaded by LINE's own bootstrapper; this project does not bundle it."
  run env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all WINE_D3D_CONFIG="$WINE_D3D_CONFIG" "$RUNNER_BIN/wine" 'C:\LineInst.exe'

  if [[ ${DRY_RUN:-0} == 1 ]]; then return 0; fi

  local launcher=''
  for _ in $(seq 1 30); do
    launcher=$(find_line_launcher)
    [[ -n "$launcher" ]] && break
    sleep 1
  done
  [[ -n "$launcher" ]] || die "LINE installer exited but LineLauncher.exe was not found"
  log "LINE installation detected: $launcher"
}

launch_line() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" ]] || die "Wine runner is missing. Run: line-linux repair"
  [[ -f "$PREFIX/system.reg" ]] || die "LINE prefix is missing. Run: line-linux install"

  if prefix_line_is_running; then
    info "LINE is already running in this Wine prefix"
    return 0
  fi

  local launcher
  launcher=$(find_line_launcher)
  [[ -n "$launcher" ]] || die "LINE launcher not found. Run: line-linux install"

  wine_env
  prepare_graphics_env
  sync_wine_dark_mode
  local win_launcher unit_suffix unit_name relative_launcher
  case "$launcher" in
    "$PREFIX"/drive_c/*) relative_launcher=${launcher#"$PREFIX"/drive_c/} ;;
    *) die "LINE launcher is outside the Wine C: drive: $launcher" ;;
  esac
  win_launcher="C:\\${relative_launcher//\//\\}"
  unit_suffix=$(printf '%s' "$PREFIX" | sha256sum | cut -c1-12)
  unit_name="line-linux-helper-$unit_suffix"
  command -v systemd-run >/dev/null 2>&1 || die "systemd-run is required to keep Wine child processes alive after the desktop launcher exits"

  local fontconfig_file=''
  if [[ -n ${LINE_FONTCONFIG_FILE:-} ]]; then
    if [[ -r "$LINE_FONTCONFIG_FILE" ]]; then
      fontconfig_file=$LINE_FONTCONFIG_FILE
    else
      die "LINE_FONTCONFIG_FILE is not readable: $LINE_FONTCONFIG_FILE"
    fi
  elif ensure_line_fontconfig; then
    fontconfig_file="$APP_HOME/fontconfig-no-noto-color-emoji.conf"
  else
    warn "Fontconfig unavailable; the Noto Color Emoji Wine crash workaround could not be enabled"
  fi

  local -a service_env=(
    -u WAYLAND_DISPLAY
    "DISPLAY=$DISPLAY"
    "XDG_SESSION_TYPE=x11"
    "WINEPREFIX=$PREFIX"
    "WINEARCH=win64"
    "WINE=$RUNNER_BIN/wine"
    "WINESERVER=$RUNNER_BIN/wineserver"
    "WINELOADER=$RUNNER_BIN/wine"
    "WINEDEBUG=-all"
    "WINE_D3D_CONFIG=$WINE_D3D_CONFIG"
  )
  [[ -n ${XAUTHORITY:-} ]] && service_env+=("XAUTHORITY=$XAUTHORITY")
  [[ -n "$fontconfig_file" ]] && service_env+=("FONTCONFIG_FILE=$fontconfig_file")

  log "Starting LINE in detached user service ($unit_name)"
  systemd-run --user --quiet --unit="$unit_name" --collect \
    --property=Type=exec --property=KillMode=process --property=TimeoutStopSec=5s \
    /usr/bin/env "${service_env[@]}" "$RUNNER_BIN/wine" "$win_launcher"
  log "LINE launch request submitted"
}
