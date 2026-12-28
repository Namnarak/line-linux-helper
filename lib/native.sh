#!/usr/bin/env bash

# Native Linux desktop integration ported from Premkub06/line-desktop-nix (MIT):
# - explorer.exe shim routes LINE's "Open folder" to the host file manager.
# - line_filedlg.dll replaces Windows File Open/Save dialogs with the host picker.
# - bin/line-file-dialog.sh calls the XDG Desktop Portal (or kdialog/zenity).
# - bin/line-xdg-open.sh opens files, folders and URLs with the host default apps.

NATIVE_PORTAL_SOURCE=src/portal-file-dialog.c

native_source_sum() {
  local sums
  sums=$(cd "$ROOT_DIR" && sha256sum "$@") || return 1
  sha256sum <<<"$sums" | cut -c1-16
}

build_explorer_shim() {
  if [[ -n ${LINE_HELPER_EXPLORER_SHIM:-} && -r ${LINE_HELPER_EXPLORER_SHIM} ]]; then
    printf '%s' "$LINE_HELPER_EXPLORER_SHIM"
    return 0
  fi
  local sum out tmp
  sum=$(native_source_sum src/explorer-xdg.c) || return 1
  out="$CACHE_HOME/explorer-shim-$sum.exe"
  if [[ ! -s $out ]]; then
    tmp=$(mktemp -d "$CACHE_HOME/explorer-build.XXXXXX") || return 1
    if ! windows_cc -municode -Wl,--subsystem,windows -s -O2 -Wall -Wextra -Werror -o "$tmp/explorer.exe" \
        "$ROOT_DIR/src/explorer-xdg.c" -lshell32 >&2 || ! mv -f "$tmp/explorer.exe" "$out"; then
      rm -rf "$tmp"
      return 1
    fi
    rm -rf "$tmp"
    find "$CACHE_HOME" -maxdepth 1 -name 'explorer-shim-*.exe' ! -name "${out##*/}" -delete
  fi
  printf '%s' "$out"
}

build_file_dialog_shim() {
  if [[ -n ${LINE_HELPER_FILE_DIALOG_SHIM:-} && -r ${LINE_HELPER_FILE_DIALOG_SHIM} ]]; then
    printf '%s' "$LINE_HELPER_FILE_DIALOG_SHIM"
    return 0
  fi
  local sum out tmp
  sum=$(native_source_sum src/file-dialog.c) || return 1
  out="$CACHE_HOME/line_filedlg-$sum.dll"
  if [[ ! -s $out ]]; then
    tmp=$(mktemp -d "$CACHE_HOME/filedlg-build.XXXXXX") || return 1
    if ! windows_cc -shared -s -O2 -Wall -Wextra -Werror -o "$tmp/line_filedlg.dll" \
        "$ROOT_DIR/src/file-dialog.c" -lole32 -lshell32 -luuid >&2 || ! mv -f "$tmp/line_filedlg.dll" "$out"; then
      rm -rf "$tmp"
      return 1
    fi
    rm -rf "$tmp"
    find "$CACHE_HOME" -maxdepth 1 -name 'line_filedlg-*.dll' ! -name "${out##*/}" -delete
  fi
  printf '%s' "$out"
}

build_portal_file_dialog() {
  if [[ -n ${LINE_HELPER_PORTAL_FILE_DIALOG:-} && -x ${LINE_HELPER_PORTAL_FILE_DIALOG} ]]; then
    printf '%s' "$LINE_HELPER_PORTAL_FILE_DIALOG"
    return 0
  fi
  local sum out tmp
  local -a dbus_flags=()
  sum=$(native_source_sum "$NATIVE_PORTAL_SOURCE") || return 1
  out="$CACHE_HOME/line-portal-file-dialog-$sum"
  if [[ ! -x $out ]]; then
    if ! pkg-config --exists dbus-1 >/dev/null 2>&1; then
      warn "libdbus-1 development files are missing; the file picker portal helper was not built"
      return 1
    fi
    read -r -a dbus_flags <<< "$(pkg-config --cflags --libs dbus-1)"
    tmp=$(mktemp -d "$CACHE_HOME/portal-build.XXXXXX") || return 1
    if ! cc -O2 -Wall -Wextra -Werror "$ROOT_DIR/$NATIVE_PORTAL_SOURCE" "${dbus_flags[@]}" \
        -o "$tmp/line-portal-file-dialog" >&2 || ! mv -f "$tmp/line-portal-file-dialog" "$out"; then
      rm -rf "$tmp"
      return 1
    fi
    chmod 0755 "$out"
    rm -rf "$tmp"
    find "$CACHE_HOME" -maxdepth 1 -name 'line-portal-file-dialog-*' ! -name "${out##*/}" -delete
  fi
  printf '%s' "$out"
}

native_stamp_path() {
  local sum
  sum=$(native_source_sum src/explorer-xdg.c src/file-dialog.c src/portal-file-dialog.c) || return 1
  sum=$(printf '%s %s %s %s' "$NATIVE_PROFILE_VERSION" "$RUNNER_NAME" "$ROOT_DIR" "$sum" | sha256sum | cut -c1-16)
  printf '%s/.line-linux-native-%s' "$PREFIX" "$sum"
}

native_windows_files_present() {
  local sys32="$PREFIX/drive_c/windows/system32"
  [[ -f $sys32/line_filedlg.dll && -f $sys32/explorer.exe && -f $PREFIX/drive_c/windows/explorer.exe ]] \
    && grep -aqF 'line-linux-helper-explorer-shim' "$sys32/explorer.exe" \
    && grep -aqF 'line-linux-helper-filedlg-shim' "$sys32/line_filedlg.dll"
}

native_status() {
  local marker
  marker=$(native_stamp_path) || return 1
  [[ -f $marker ]] && native_windows_files_present
}

# Prints the .reg lines for host file dialogs, file manager, URL handlers and
# the explorer.exe override. Paths use Wine's C: drive and start.exe /unix.
native_registry_reg() {
  local opener="$ROOT_DIR/bin/line-xdg-open.sh" cmd
  cmd='@="C:\\windows\\system32\\start.exe /unix \"'"$opener"'\" \"%1\""'
  printf '%s\n' \
    '[HKEY_CURRENT_USER\Software\Wine\DllOverrides]' \
    '"winemenubuilder.exe"=""' \
    '"explorer.exe"="native,builtin"' \
    '' \
    '[-HKEY_CLASSES_ROOT\Folder\shell\open\ddeexec]' \
    '[HKEY_CLASSES_ROOT\Folder\shell\open\command]' \
    "$cmd" \
    '' \
    '[-HKEY_CLASSES_ROOT\Directory\shell\open\ddeexec]' \
    '[HKEY_CLASSES_ROOT\Directory\shell\open\command]' \
    "$cmd" \
    '' \
    '[HKEY_CLASSES_ROOT\Unknown\shell\openas\command]' \
    "$cmd" \
    '' \
    '[HKEY_CLASSES_ROOT\*\shell\open\command]' \
    "$cmd" \
    '' \
    '[HKEY_LOCAL_MACHINE\Software\Classes\CLSID\{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}\InprocServer32]' \
    '@="C:\\windows\\system32\\line_filedlg.dll"' \
    '"ThreadingModel"="Apartment"' \
    '' \
    '[HKEY_LOCAL_MACHINE\Software\Classes\CLSID\{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}\InprocServer32]' \
    '@="C:\\windows\\system32\\line_filedlg.dll"' \
    '"ThreadingModel"="Apartment"' \
    '' \
    '[HKEY_CURRENT_USER\Software\Classes\CLSID\{DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7}\InprocServer32]' \
    '@="C:\\windows\\system32\\line_filedlg.dll"' \
    '"ThreadingModel"="Apartment"' \
    '' \
    '[HKEY_CURRENT_USER\Software\Classes\CLSID\{C0B4E2F3-BA21-4773-8DBA-335EC946EB8B}\InprocServer32]' \
    '@="C:\\windows\\system32\\line_filedlg.dll"' \
    '"ThreadingModel"="Apartment"'
}

install_native_integration() {
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would install native Linux file picker, host file manager shim and URL handlers"
    return 0
  fi
  # shellcheck disable=SC2034 # read by wine_env and import_registry
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env

  local sys32="$PREFIX/drive_c/windows/system32" win_dir="$PREFIX/drive_c/windows"
  if [[ ! -d $sys32 ]]; then
    warn "Wine prefix system32 directory is missing; native Linux integration skipped"
    return 0
  fi

  local current=0 windows_ready=0 portal='' explorer='' fdlg=''
  if native_status; then
    current=1
    windows_ready=1
    info "Native Linux file picker and host file manager shims are already installed"
  fi

  if [[ $current -eq 1 ]]; then
    if [[ ! -x "$APP_HOME/line-portal-file-dialog" ]] && portal=$(build_portal_file_dialog); then
      install -m 0755 "$portal" "$APP_HOME/line-portal-file-dialog" \
        || warn "Could not install the portal file dialog helper"
    fi
  else
    if portal=$(build_portal_file_dialog); then
      install -m 0755 "$portal" "$APP_HOME/line-portal-file-dialog" \
        || warn "Could not install the portal file dialog helper"
    else
      warn "The file picker portal helper was not built; kdialog or zenity will be used"
    fi

    if explorer=$(build_explorer_shim) && fdlg=$(build_file_dialog_shim); then
      if [[ -f "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows/explorer.exe" ]]; then
        if ! {
          install -m 0755 "$RUNNERS_HOME/$RUNNER_NAME/lib/wine/x86_64-windows/explorer.exe" "$sys32/explorer_real.exe" \
            && install -m 0755 "$explorer" "$sys32/explorer.exe" \
            && install -m 0755 "$explorer" "$win_dir/explorer.exe"
        }; then
          warn "Could not install the host file manager shim"
        fi
      else
        warn "Wine's builtin explorer.exe is missing; host file manager integration skipped"
      fi
      install -m 0644 "$fdlg" "$sys32/line_filedlg.dll" || warn "Could not install line_filedlg.dll"
      if native_windows_files_present; then
        windows_ready=1
      else
        warn "Native file picker and host file manager shims did not install correctly; skipping registry setup"
      fi
    else
      warn "Native Windows shims were not built; they need a MinGW-w64 or Zig compiler, or uv to fetch Zig"
    fi
  fi

  if [[ $windows_ready -eq 1 ]]; then
    if native_registry_reg | import_registry; then
      if [[ $current -eq 0 ]]; then
        rm -f "$PREFIX"/.line-linux-native-*
        touch "$(native_stamp_path)"
        log "Native Linux file picker and host file manager integration installed"
      else
        info "Native integration registry refreshed"
      fi
    else
      warn "Could not register the native file picker and host file handlers"
    fi
  fi
}
