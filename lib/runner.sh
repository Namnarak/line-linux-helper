#!/usr/bin/env bash

ensure_osslsigncode() {
  if command -v osslsigncode >/dev/null 2>&1; then
    OSSLSIGNCODE=$(command -v osslsigncode)
    return 0
  fi

  local tool_dir="$TOOLS_HOME/osslsigncode-$OSSLSIGNCODE_TAG"
  local src="$CACHE_HOME/osslsigncode-src-$OSSLSIGNCODE_TAG"
  local build="$CACHE_HOME/osslsigncode-build-$OSSLSIGNCODE_TAG"
  OSSLSIGNCODE="$tool_dir/osslsigncode"
  [[ -x "$OSSLSIGNCODE" ]] && return 0

  log "Building osslsigncode $OSSLSIGNCODE_TAG locally (no system install)"
  run rm -rf "$src" "$build"
  run git clone --quiet --depth 1 --branch "$OSSLSIGNCODE_TAG" "$OSSLSIGNCODE_REPO" "$src"
  if [[ ${DRY_RUN:-0} != 1 ]]; then
    local got
    got=$(git -C "$src" rev-parse HEAD)
    [[ "$got" == "$OSSLSIGNCODE_COMMIT" ]] || die "osslsigncode commit mismatch: expected $OSSLSIGNCODE_COMMIT, got $got"
  fi
  run cmake -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release
  run cmake --build "$build" --parallel
  run mkdir -p "$tool_dir"
  run cp "$build/osslsigncode" "$OSSLSIGNCODE"
  run chmod 0755 "$OSSLSIGNCODE"
}

runner_marker_path() {
  printf '%s/.line-linux-runtime-%s' "$PREFIX" "$RUNNER_NAME"
}

check_runner_dependencies() {
  local wine="$RUNNER_BIN/wine"
  [[ -x "$wine" ]] || return 1
  command -v ldd >/dev/null 2>&1 || return 0
  local missing
  missing=$(ldd "$wine" 2>/dev/null | awk '/not found/{print $1}' || true)
  if [[ -n "$missing" ]]; then
    warn "Wine runtime is missing host libraries:"
    while IFS= read -r lib; do warn "  $lib"; done <<<"$missing"
    return 1
  fi
  return 0
}

# Persistently disable Wine's Start Menu mirroring in this dedicated prefix.
# The environment override is still applied at launch as a second guard.
ensure_wine_menu_builder_registry() {
  local wine="$RUNNER_BIN/wine"
  [[ -x $wine && -f "$PREFIX/system.reg" ]] || return 0

  # user.reg is already the authoritative persisted state. Avoid reopening the
  # prefix with a different Wine build when the override is already present.
  if [[ -r "$PREFIX/user.reg" ]] && \
    grep -Fq '"winemenubuilder.exe"=""' "$PREFIX/user.reg"; then
    return 0
  fi

  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would disable winemenubuilder.exe in the LINE Wine prefix"
    return 0
  fi

  if env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all \
    WINEDLLOVERRIDES=winemenubuilder.exe=d \
    "$wine" reg add 'HKCU\Software\Wine\DllOverrides' \
      /v winemenubuilder.exe /t REG_SZ /d '' /f >/dev/null 2>&1; then
    log "Disabled Wine Start Menu integration in the LINE prefix"
  else
    warn "Could not persist the winemenubuilder.exe override; the launch environment will still disable it"
  fi
}

prefix_line_is_running() {
  local proc cmd proc_env
  for proc in /proc/[0-9]*; do
    [[ -r "$proc/environ" && -r "$proc/cmdline" ]] || continue
    if ! proc_env=$({ tr '\0' '\n' < "$proc/environ"; } 2>/dev/null); then
      continue
    fi
    if grep -Fxq "WINEPREFIX=$PREFIX" <<<"$proc_env"; then
      cmd=$({ tr '\0' ' ' < "$proc/cmdline"; } 2>/dev/null || true)
      case "$cmd" in
        *LINE.exe*|*LineLauncher.exe*|*LineInst.exe*) return 0 ;;
      esac
    fi
  done
  return 1
}

backup_prefix_for_migration() {
  local parent base size_kb free_kb stamp backup
  parent=$(dirname "$PREFIX")
  base=$(basename "$PREFIX")
  size_kb=$(du -sk "$PREFIX" | awk '{print $1}')
  # The backup is written to CACHE_HOME, which can be on a different filesystem.
  free_kb=$(df -Pk "$CACHE_HOME" | awk 'NR==2 {print $4}')
  [[ "$size_kb" =~ ^[0-9]+$ && "$free_kb" =~ ^[0-9]+$ ]] || die "Unable to check free space before Wine prefix migration"
  if (( free_kb < size_kb + 16384 )); then
    die "Not enough free space to safely back up the LINE prefix before migration"
  fi
  stamp=$(date +%Y%m%d-%H%M%S)
  backup="$CACHE_HOME/prefix-backup-${stamp}-$$.tar.gz"
  tar -czf "$backup" -C "$parent" "$base" || {
    rm -f "$backup"
    die "Could not create LINE prefix backup; migration cancelled"
  }
  tar -tzf "$backup" >/dev/null || {
    rm -f "$backup"
    die "LINE prefix backup verification failed; migration cancelled"
  }
  printf '%s' "$backup"
}

ensure_runner() {
  local runner_dir="$RUNNERS_HOME/$RUNNER_NAME"
  local archive="$CACHE_HOME/$RUNNER_NAME.tar.xz"

  if [[ -n ${LINE_HELPER_RUNNER_DIR:-} ]]; then
    if [[ ! -x $LINE_HELPER_RUNNER_DIR/bin/wine || ! -x $LINE_HELPER_RUNNER_DIR/bin/wineserver || ! -x $LINE_HELPER_RUNNER_DIR/bin/wineboot ]]; then
      die "LINE_HELPER_RUNNER_DIR is not a valid Wine runner: $LINE_HELPER_RUNNER_DIR"
    fi
    run mkdir -p "$RUNNERS_HOME"
    run rm -rf "$runner_dir"
    run ln -s "$LINE_HELPER_RUNNER_DIR" "$runner_dir"
    RUNNER_BIN="$runner_dir/bin"
    info "Using packaged Wine runner: $LINE_HELPER_RUNNER_DIR"
    [[ ${DRY_RUN:-0} == 1 ]] || check_runner_dependencies || die "Wine runtime dependencies are incomplete"
    return 0
  fi

  RUNNER_BIN="$runner_dir/bin"
  if [[ -x "$RUNNER_BIN/wine" && -x "$RUNNER_BIN/wineserver" && -x "$RUNNER_BIN/wineboot" ]]; then
    info "Wine Staging runner already installed: $runner_dir"
    check_runner_dependencies || die "Wine runtime dependencies are incomplete"
    return 0
  fi

  log "Downloading pinned Wine Staging $RUNNER_VERSION (WoW64)"
  run curl --proto '=https' --tlsv1.2 -fL --retry 3 --connect-timeout 15 \
    "$RUNNER_URL" -o "$archive"

  if [[ ${DRY_RUN:-0} != 1 ]]; then
    local got
    got=$(sha256_file "$archive")
    [[ "$got" == "$RUNNER_SHA256" ]] || die "Runner SHA256 mismatch. Expected $RUNNER_SHA256, got $got"
  fi

  local temp="$CACHE_HOME/runner-extract.$$"
  run rm -rf "$temp"
  run mkdir -p "$temp" "$RUNNERS_HOME"
  run tar -xJf "$archive" -C "$temp"

  if [[ ${DRY_RUN:-0} != 1 ]]; then
    local wine_path root
    wine_path=$(find "$temp" -path '*/bin/wine' -print -quit)
    [[ -n "$wine_path" ]] || die "Downloaded runner does not contain bin/wine"
    root=${wine_path%/bin/wine}
    [[ -x "$root/bin/wineserver" && -x "$root/bin/wineboot" ]] || die "Downloaded runner is missing wineserver or wineboot"
    rm -rf "$runner_dir"
    mv "$root" "$runner_dir"
    rm -rf "$temp"
    RUNNER_BIN="$runner_dir/bin"
    check_runner_dependencies || die "Wine runtime dependencies are incomplete"
    log "Runner installed: $("$RUNNER_BIN/wine" --version)"
  fi
}

# The runtime marker names a Wine version, not a build. Another build of the same
# version replaces the signed DLLs on its first start, and LINE then refuses to run.
# Runs in a subshell so the operation lock and Wine environment do not leak into launch.
refresh_prefix_for_new_build() (
  local record="$PREFIX/.line-linux-wine-build" build
  build=$(readlink -f "$RUNNER_BIN/wine")
  ensure_osslsigncode
  [[ $(cat "$record" 2>/dev/null) == "$build" ]] && signing_is_current 2>/dev/null && return 0

  acquire_operation_lock
  log "Refreshing the LINE prefix for this Wine build (takes a minute or two)"
  # -i keeps wineboot from running autostart entries: LINE's would start it unsigned.
  env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all "$RUNNER_BIN/wineboot" -i -u
  env WINEPREFIX="$PREFIX" "$RUNNER_BIN/wineserver" -w
  install_emoji
  install_native_integration
  sign_wine_dlls
  printf '%s\n' "$build" > "$record"
)

ensure_prefix() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env
  export PREFIX_RUNTIME_CHANGED=0
  local marker
  marker=$(runner_marker_path)

  if [[ ! -f "$PREFIX/system.reg" ]]; then
    log "Creating isolated 64-bit Wine prefix: $PREFIX"
    run mkdir -p "$PREFIX"
    run env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all "$RUNNER_BIN/wineboot" -i -u
    if [[ ${DRY_RUN:-0} != 1 ]]; then
      touch "$marker"
      export PREFIX_RUNTIME_CHANGED=1
      ensure_wine_menu_builder_registry
    fi
    return 0
  fi

  if [[ -f "$marker" ]]; then
    info "Wine prefix already matches runtime: $RUNNER_VERSION"
    ensure_wine_menu_builder_registry
    return 0
  fi

  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would back up and migrate existing LINE prefix to Wine Staging $RUNNER_VERSION"
    run env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all "$RUNNER_BIN/wineboot" -i -u
    info "Would disable winemenubuilder.exe after the prefix migration"
    return 0
  fi

  if prefix_line_is_running; then
    die "LINE is running in this Wine prefix. Close LINE before migrating the Wine runtime."
  fi

  local backup parent
  backup=$(backup_prefix_for_migration)
  parent=$(dirname "$PREFIX")
  log "Created pre-migration backup: $backup"
  log "Migrating existing LINE prefix to Wine Staging $RUNNER_VERSION"
  env WINEPREFIX="$PREFIX" "$RUNNER_BIN/wineserver" -k >/dev/null 2>&1 || true

  if ! env WINEPREFIX="$PREFIX" WINEARCH=win64 WINEDEBUG=-all "$RUNNER_BIN/wineboot" -i -u; then
    warn "Wine prefix migration failed; attempting rollback from the verified backup"
    env WINEPREFIX="$PREFIX" "$RUNNER_BIN/wineserver" -k >/dev/null 2>&1 || true
    rm -rf "$PREFIX"
    if ! tar -xzf "$backup" -C "$parent"; then
      die "Automatic rollback failed. Preserve and restore this backup manually: $backup"
    fi
    die "Wine prefix migration failed; the original LINE prefix was restored"
  fi

  find "$PREFIX" -maxdepth 1 -type f -name '.line-linux-runtime-*' -delete 2>/dev/null || true
  find "$PREFIX" -maxdepth 1 -type f -name '.line-linux-signing-profile-*' -delete 2>/dev/null || true
  find "$PREFIX" -maxdepth 1 -type f -name '.line-linux-font-profile-*' -delete 2>/dev/null || true
  find "$PREFIX" -maxdepth 1 -type f -name '.line-linux-graphics-profile-*' -delete 2>/dev/null || true
  touch "$marker"
  export PREFIX_RUNTIME_CHANGED=1
  ensure_wine_menu_builder_registry
  log "Prefix migration complete; verified backup retained at: $backup"
}
