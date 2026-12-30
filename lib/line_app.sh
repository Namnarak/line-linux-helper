#!/usr/bin/env bash

# Detect a running fcitx5 or IBus daemon when the desktop session did not export
# XMODIFIERS. LINE runs under XWayland/Wine and needs the host IME modules.
detect_host_ime() {
  [[ -z ${XMODIFIERS:-} ]] || return 0
  local proc_comm comm detected=''
  for proc_comm in "${LINE_PROC_ROOT:-/proc}"/[0-9]*/comm; do
    [[ -r $proc_comm ]] || continue
    read -r comm < "$proc_comm" 2>/dev/null || continue
    case "$comm" in
      fcitx5|.fcitx5-wrapped|fcitx|.fcitx-wrapped) detected=fcitx; break ;;
      ibus-daemon|.ibus-daemon-wr*) detected=ibus ;;
    esac
  done
  if [[ -n $detected ]]; then
    export XMODIFIERS="@im=$detected"
    export GTK_IM_MODULE="${GTK_IM_MODULE:-$detected}"
    export QT_IM_MODULE="${QT_IM_MODULE:-$detected}"
    export SDL_IM_MODULE="${SDL_IM_MODULE:-$detected}"
  fi
}

prepare_graphics_env() {
  validate_runtime_config
  detect_host_ime
  configure_gl_wrapper
  export WINE_D3D_CONFIG="renderer=$WINED3D_RENDERER"
  if [[ $DISPLAY_BACKEND == wayland ]]; then
    [[ -n ${WAYLAND_DISPLAY:-} ]] || die "No Wayland display is available. Run LINE from a Wayland session."
    unset DISPLAY || true
    export XDG_SESSION_TYPE=wayland
    return 0
  fi
  [[ -n ${DISPLAY:-} ]] || die "No X11/XWayland DISPLAY is available. Run LINE from a graphical desktop session."
  ensure_xauthority
  # This stable profile uses XWayland; use --wayland for native Wine Wayland.
  export XDG_SESSION_TYPE=x11
  unset WAYLAND_DISPLAY || true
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
  local -a install_cmd=("${GL_WRAPPER[@]}" "$RUNNER_BIN/wine" 'C:\LineInst.exe')
  run env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all WINE_D3D_CONFIG="$WINE_D3D_CONFIG" "${GL_ENV[@]}" "${install_cmd[@]}"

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

# Stop a wineserver for this prefix that belongs to a different Wine build (for
# example after switching to a patched runner of the same version). New clients
# cannot talk to it: "wine client error:0: version mismatch".
# Only call this when LINE is not running.
stop_stale_wineserver() {
  local want proc exe pid
  want=$(readlink -f "$RUNNER_BIN/wineserver") || return 0
  for proc in /proc/[0-9]*; do
    exe=$(readlink "$proc/exe" 2>/dev/null) || continue
    exe=${exe% (deleted)}
    [[ ${exe##*/} == wineserver && $exe != "$want" ]] || continue
    { tr '\0' '\n' < "$proc/environ" | grep -Fxq "WINEPREFIX=$PREFIX"; } 2>/dev/null || continue
    pid=${proc#/proc/}
    info "Stopping a wineserver left over from another Wine build (PID $pid)"
    kill "$pid" 2>/dev/null || continue
    for _ in {1..50}; do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
    done
  done
}

launch_line() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" ]] || die "Wine runner is missing. Run: line-linux repair"
  [[ -f "$PREFIX/system.reg" ]] || die "LINE prefix is missing. Run: line-linux install"

  ensure_wine_menu_builder_registry
  cleanup_legacy_wine_desktop_entries
  (( LEGACY_WINE_ENTRIES_REMOVED == 0 )) || refresh_desktop_database

  if prefix_line_is_running; then
    info "LINE is already running in this Wine prefix; restoring its window"
    local existing=''
    existing=$(find_line_exe)
    [[ -n $existing ]] || existing=$(find_line_launcher)
    if [[ -n $existing && ( -n ${DISPLAY:-} || ( $DISPLAY_BACKEND == wayland && -n ${WAYLAND_DISPLAY:-} ) ) ]]; then
      wine_env
      prepare_graphics_env
      local relative_existing win_existing=''
      case "$existing" in
        "$PREFIX"/drive_c/*) relative_existing=${existing#"$PREFIX"/drive_c/} ;;
      esac
      if [[ -n $relative_existing ]]; then
        win_existing="C:\\${relative_existing//\//\\}"
        timeout 10s env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all WINE_D3D_CONFIG="$WINE_D3D_CONFIG" \
          "${GL_ENV[@]}" "${GL_WRAPPER[@]}" "$RUNNER_BIN/wine" "$win_existing" >/dev/null 2>&1 || true
      fi
    fi
    return 0
  fi

  local launcher
  launcher=$(find_line_launcher)
  [[ -n "$launcher" ]] || die "LINE launcher not found. Run: line-linux install"

  stop_stale_wineserver
  refresh_prefix_for_new_build

  export LINE_HOST_WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}"
  export LINE_HOST_XDG_SESSION_TYPE="${XDG_SESSION_TYPE:-}"
  export LINE_HOST_LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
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

  local -a service_env=(
    "PATH=$RUNNER_BIN:${PATH:-/usr/local/bin:/usr/bin:/bin}"
    "DISPLAY=${DISPLAY:-}"
    "XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-x11}"
    "WINEPREFIX=$PREFIX"
    "WINEARCH=win64"
    "WINE=$RUNNER_BIN/wine"
    "WINESERVER=$RUNNER_BIN/wineserver"
    "WINELOADER=$RUNNER_BIN/wine"
    "WINEDLLOVERRIDES=${WINEDLLOVERRIDES:-winemenubuilder.exe=d}"
    "WINEDEBUG=-all"
    "WINE_D3D_CONFIG=$WINE_D3D_CONFIG"
    "LINE_HOST_WAYLAND_DISPLAY=${LINE_HOST_WAYLAND_DISPLAY:-}"
    "LINE_HOST_XDG_SESSION_TYPE=${LINE_HOST_XDG_SESSION_TYPE:-}"
    "LINE_HOST_LD_LIBRARY_PATH=${LINE_HOST_LD_LIBRARY_PATH:-}"
    "LINE_XDG_OPEN_BIN=$ROOT_DIR/bin/line-xdg-open.sh"
    "LINE_FILE_DIALOG_BIN=$ROOT_DIR/bin/line-file-dialog.sh"
    "LINE_PORTAL_FILE_DIALOG=$APP_HOME/line-portal-file-dialog"
  )
  [[ -n ${XAUTHORITY:-} ]] && service_env+=("XAUTHORITY=$XAUTHORITY")
  [[ -n ${FONTCONFIG_FILE:-} ]] && service_env+=("FONTCONFIG_FILE=$FONTCONFIG_FILE")
  [[ -n ${XMODIFIERS:-} ]] && service_env+=("XMODIFIERS=$XMODIFIERS")
  [[ -n ${GTK_IM_MODULE:-} ]] && service_env+=("GTK_IM_MODULE=$GTK_IM_MODULE")
  [[ -n ${QT_IM_MODULE:-} ]] && service_env+=("QT_IM_MODULE=$QT_IM_MODULE")
  [[ -n ${SDL_IM_MODULE:-} ]] && service_env+=("SDL_IM_MODULE=$SDL_IM_MODULE")
  [[ -n ${XDG_CURRENT_DESKTOP:-} ]] && service_env+=("XDG_CURRENT_DESKTOP=$XDG_CURRENT_DESKTOP")
  [[ -n ${XDG_RUNTIME_DIR:-} ]] && service_env+=("XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR")
  [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]] && service_env+=("DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS")
  if [[ $DISPLAY_BACKEND == wayland ]]; then
    service_env+=("WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-}")
  else
    service_env=(-u WAYLAND_DISPLAY "${service_env[@]}")
  fi

  local -a launch_cmd=("${GL_WRAPPER[@]}" "$RUNNER_BIN/wine" "$win_launcher")
  log "Starting LINE in detached user service ($unit_name)"
  systemd-run --user --quiet --unit="$unit_name" --collect \
    --property=Type=exec --property=KillMode=process --property=TimeoutStopSec=5s \
    /usr/bin/env "${service_env[@]}" "${GL_ENV[@]}" "${launch_cmd[@]}"
  log "LINE launch request submitted"
}

winecfg_line() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" ]] || die "Wine runner is missing. Run: line-linux repair"
  [[ -d "$PREFIX" ]] || die "LINE prefix is missing. Run: line-linux install"
  wine_env
  prepare_graphics_env
  local -a winecfg_cmd=("${GL_WRAPPER[@]}" "$RUNNER_BIN/wine" winecfg)
  exec env "${GL_ENV[@]}" "${winecfg_cmd[@]}"
}
