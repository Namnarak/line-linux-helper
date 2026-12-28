#!/usr/bin/env bash

install_shadow_fix() {
  if [[ $DISPLAY_BACKEND == wayland ]]; then
    info "LINE shadow fix skipped: native Wayland mode uses no X11 shadow window."
    return 0
  fi
  if [[ -z ${DISPLAY:-} ]]; then
    info "LINE shadow fix skipped: no X11 or XWayland DISPLAY."
    return 0
  fi
  ensure_xauthority
  if ! command -v systemctl >/dev/null || ! systemctl --user show-environment >/dev/null 2>&1; then
    warn "LINE shadow fix skipped: user systemd unavailable."
    return 0
  fi
  if [[ -z ${LINE_HELPER_SHADOW_FIX_BIN:-} ]] && { ! command -v pkg-config >/dev/null || ! pkg-config --exists xcb || ! command -v cc >/dev/null; }; then
    warn "LINE shadow fix skipped: compiler or XCB headers unavailable."
    return 0
  fi
  if [[ ${DRY_RUN:-0} == 1 ]]; then info "Would install LINE shadow service"; return 0; fi
  local unitdir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" binary="$APP_HOME/line-shadow-fix"
  local -a xcb_flags=()
  mkdir -p "$unitdir"
  if [[ -n ${LINE_HELPER_SHADOW_FIX_BIN:-} && -x ${LINE_HELPER_SHADOW_FIX_BIN} ]]; then
    if ! install -m 0755 "$LINE_HELPER_SHADOW_FIX_BIN" "$binary.new"; then
      warn "Could not install the prebuilt shadow fix; skipping."
      rm -f "$binary.new"
      return 0
    fi
  else
    read -r -a xcb_flags <<< "$(pkg-config --cflags --libs xcb)"
    if ! cc -std=c11 -O2 -Wall -Wextra -Werror "$ROOT_DIR/src/line-shadow-fix.c" "${xcb_flags[@]}" -o "$binary.new"; then
      warn "Could not compile shadow fix; skipping."
      rm -f "$binary.new"
      return 0
    fi
  fi
  if systemctl --user is-enabled --quiet line-shadow-fix.service 2>/dev/null || systemctl --user is-active --quiet line-shadow-fix.service 2>/dev/null; then
    if [[ -f "$unitdir/line-shadow-fix.service" ]] && grep -Fxq 'ExecStart=%h/.local/bin/line-shadow-fix' "$unitdir/line-shadow-fix.service"; then
      if ! systemctl --user disable --now line-shadow-fix.service; then
        warn "Could not stop the previous shadow service; leaving it unchanged."
        rm -f "$binary.new"
        return 0
      fi
      info "Disabled the previous shadow service; replacing it with the integrated service."
    else
      warn "An unrecognized line-shadow-fix.service is active or enabled; skipping the integrated service to avoid a conflict."
      rm -f "$binary.new"
      return 0
    fi
  fi
  systemctl --user stop line-linux-shadow.service >/dev/null 2>&1 || true
  mv "$binary.new" "$binary"
  cat > "$unitdir/line-linux-shadow.service" <<UNIT
[Unit]
Description=LINE X11/XWayland shadow and desktop integration
PartOf=graphical-session.target
After=graphical-session-pre.target
ConditionEnvironment=DISPLAY
[Service]
ExecStart="$binary"
Restart=on-failure
RestartSec=3s
NoNewPrivileges=yes
[Install]
WantedBy=graphical-session.target
UNIT
  systemctl --user import-environment DISPLAY || true
  [[ -z ${XAUTHORITY:-} ]] || systemctl --user import-environment XAUTHORITY || true
  [[ -z ${XDG_SESSION_TYPE:-} ]] || systemctl --user import-environment XDG_SESSION_TYPE || true
  [[ -z ${XDG_CURRENT_DESKTOP:-} ]] || systemctl --user import-environment XDG_CURRENT_DESKTOP || true
  systemctl --user daemon-reload || true
  if systemctl --user enable --now line-linux-shadow.service; then
    log "LINE shadow service enabled and started"
  else
    warn "Could not start shadow service; check: systemctl --user status line-linux-shadow.service"
  fi
}

kwin_rule() {
  local desktop=${XDG_CURRENT_DESKTOP:-}
  [[ ${desktop,,} == *kde* ]] || return 0
  local readcmd writecmd id=line-linux-helper-rule file=kwinrulesrc list
  readcmd=$(command -v kreadconfig6 || command -v kreadconfig5 || true)
  writecmd=$(command -v kwriteconfig6 || command -v kwriteconfig5 || true)
  [[ -n "$readcmd" && -n "$writecmd" ]] || { warn "KWin configuration tools unavailable; skipping rule"; return 0; }
  [[ ${DRY_RUN:-0} != 1 ]] || { info "Would configure KWin rule"; return 0; }
  list=$("$readcmd" --file "$file" --group General --key rules --default '')
  if [[ ${1:-install} == remove ]]; then
    list=$(printf '%s' "$list" | awk -v RS=, -v ORS=, -v id="$id" '$0 != id && $0 != "" {print}' | sed 's/,$//')
    "$writecmd" --file "$file" --group "$id" --delete
  else
    case ",$list," in *",$id,"*) ;; *) list="${list:+$list,}$id" ;; esac
    "$writecmd" --file "$file" --group "$id" --key Description 'LINE Linux Helper'
    "$writecmd" --file "$file" --group "$id" --key wmclass line.exe
    "$writecmd" --file "$file" --group "$id" --key wmclassmatch 1
    "$writecmd" --file "$file" --group "$id" --key types 1
    "$writecmd" --file "$file" --group "$id" --key desktopfile line-linux-helper
    "$writecmd" --file "$file" --group "$id" --key desktopfilerule 2
  fi
  "$writecmd" --file "$file" --group General --key rules "$list"
  local count=0 item
  local -a items
  IFS=, read -ra items <<< "$list"
  for item in "${items[@]}"; do [[ -z "$item" ]] || ((count+=1)); done
  "$writecmd" --file "$file" --group General --key count "$count"
  if command -v qdbus6 >/dev/null; then qdbus6 org.kde.KWin /KWin org.kde.KWin.reconfigure >/dev/null 2>&1 || true; fi
}

remove_integration() {
  systemctl --user disable --now line-linux-shadow.service >/dev/null 2>&1 || true
  rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/line-linux-shadow.service"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  kwin_rule remove
}
