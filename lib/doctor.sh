#!/usr/bin/env bash

doctor_line() {
  local failures=0
  printf '%sLINE Linux Helper Doctor%s\n\n' "$C_BOLD" "$C_RESET"

  detect_distro
  printf '%-24s %s\n' 'Distribution:' "${PRETTY_NAME:-$DISTRO_ID}"
  printf '%-24s %s\n' 'Architecture:' "$(uname -m)"
  printf '%-24s %s\n' 'Session:' "${XDG_SESSION_TYPE:-unknown}"
  printf '%-24s %s\n' 'DISPLAY:' "${DISPLAY:-none}"
  printf '%-24s %s\n' 'Helper version:' "$HELPER_VERSION"
  printf '%-24s %s\n' 'Runtime family:' "$RUNTIME_FAMILY"
  printf '%-24s %s\n' 'Managed display:' "$DISPLAY_BACKEND"
  printf '%-24s %s\n' 'Managed graphics:' "$GRAPHICS_BACKEND/$WINED3D_RENDERER"
  printf '%-24s %s\n' 'Compatibility profile:' "sign=$SIGNING_PROFILE_VERSION font=$FONT_PROFILE_VERSION graphics=$GRAPHICS_PROFILE_VERSION"
  printf '%-24s %s\n' 'Prefix:' "$PREFIX"

  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  if [[ -x "$RUNNER_BIN/wine" ]]; then
    printf '%-24s %s\n' 'Runner:' "$("$RUNNER_BIN/wine" --version 2>/dev/null || echo present)"
    if check_runner_dependencies; then
      printf '%-24s %s\n' 'Wine host libraries:' 'OK'
    else
      printf '%-24s %s\n' 'Wine host libraries:' 'MISSING'
      failures=$((failures + 1))
    fi
  else
    printf '%-24s %s\n' 'Runner:' 'MISSING'
    failures=$((failures + 1))
  fi

  if [[ -f "$PREFIX/system.reg" ]]; then
    printf '%-24s %s\n' 'Wine prefix:' 'OK'
    if [[ -f "$(runner_marker_path)" ]]; then
      printf '%-24s %s\n' 'Prefix/runtime match:' 'OK'
    else
      printf '%-24s %s\n' 'Prefix/runtime match:' 'MISMATCH / RUN REPAIR'
      failures=$((failures + 1))
    fi
    if graphics_profile_status; then
      printf '%-24s %s\n' 'Graphics profile:' 'WineD3D / OpenGL'
    else
      printf '%-24s %s\n' 'Graphics profile:' 'MISSING / REPAIR NEEDED'
      failures=$((failures + 1))
    fi
    if emoji_status; then
      printf '%-24s %s\n' 'Color emoji:' 'Twemoji Mozilla'
    else
      printf '%-24s %s\n' 'Color emoji:' 'NOT INSTALLED (line-linux repair --fonts)'
    fi
    if native_status; then
      printf '%-24s %s\n' 'Native integration:' 'File picker / host apps'
    else
      printf '%-24s %s\n' 'Native integration:' 'NOT INSTALLED (line-linux repair --native)'
    fi
    local renderer=''
    renderer=$(host_gl_renderer 2>/dev/null || true)
    if [[ -n "$renderer" ]]; then
      printf '%-24s %s\n' 'Host OpenGL renderer:' "$renderer"
    else
      printf '%-24s %s\n' 'Host OpenGL renderer:' 'UNKNOWN (glxinfo unavailable)'
    fi
  else
    printf '%-24s %s\n' 'Wine prefix:' 'MISSING'
    failures=$((failures + 1))
  fi

  local launcher exe
  launcher=$(find_line_launcher)
  exe=$(find_line_exe)
  if [[ -n "$launcher" && -n "$exe" ]]; then
    printf '%-24s %s\n' 'LINE installation:' 'FOUND'
    printf '%-24s %s\n' 'LINE executable:' "$exe"
    printf '%-24s %s\n' 'LINE version:' "$(line_version 2>/dev/null || echo unknown)"
  else
    printf '%-24s %s\n' 'LINE installation:' 'NOT FOUND'
    failures=$((failures + 1))
  fi

  local verifier=''
  if command -v osslsigncode >/dev/null 2>&1; then
    verifier=$(command -v osslsigncode)
  elif [[ -x "$TOOLS_HOME/osslsigncode-$OSSLSIGNCODE_TAG/osslsigncode" ]]; then
    verifier="$TOOLS_HOME/osslsigncode-$OSSLSIGNCODE_TAG/osslsigncode"
  fi

  if [[ -n "$verifier" && -f "$PREFIX/drive_c/windows/system32/crypt32.dll" ]]; then
    local verify_out current_digest calculated_digest
    verify_out=$("$verifier" verify -in "$PREFIX/drive_c/windows/system32/crypt32.dll" 2>&1 || true)
    current_digest=$(awk '/Current message digest/{print $NF; exit}' <<<"$verify_out")
    calculated_digest=$(awk '/Calculated message digest/{print $NF; exit}' <<<"$verify_out")
    if grep -Fq 'CN=Microsoft Windows' <<<"$verify_out" && [[ -n "$current_digest" && "$current_digest" == "$calculated_digest" ]]; then
      printf '%-24s %s\n' 'Compatibility signature:' 'OK'
    else
      printf '%-24s %s\n' 'Compatibility signature:' 'MISSING / REPAIR NEEDED'
      failures=$((failures + 1))
    fi
  else
    printf '%-24s %s\n' 'Compatibility signature:' 'UNKNOWN (verifier unavailable)'
  fi

  if font_profile_status; then
    printf '%-24s %s\n' 'Font rendering profile:' 'RGB / gamma 1400'
  else
    printf '%-24s %s\n' 'Font rendering profile:' 'MISSING / REPAIR NEEDED'
    failures=$((failures + 1))
  fi

  if command -v fc-match >/dev/null 2>&1; then
    local thai_family
    thai_family=$(fc-match -f '%{family}' 'Noto Sans Thai' 2>/dev/null | head -1 || true)
    if [[ "$thai_family" == *'Noto Sans Thai'* ]]; then
      printf '%-24s %s\n' 'Thai font fallback:' "$thai_family"
    else
      printf '%-24s %s\n' 'Thai font fallback:' 'Noto Sans Thai not found'
      failures=$((failures + 1))
    fi
  else
    printf '%-24s %s\n' 'Thai font fallback:' 'UNKNOWN (fontconfig missing)'
  fi

  local prefix_running=0 proc cmd
  for proc in /proc/[0-9]*; do
    [[ -r "$proc/environ" && -r "$proc/cmdline" ]] || continue
    if { tr '\0' '\n' < "$proc/environ"; } 2>/dev/null | grep -Fxq "WINEPREFIX=$PREFIX"; then
      cmd=$({ tr '\0' ' ' < "$proc/cmdline"; } 2>/dev/null || true)
      if [[ "$cmd" == *'LINE.exe'* ]]; then
        prefix_running=1
        break
      fi
    fi
  done
  if [[ $prefix_running == 1 ]]; then
    printf '%-24s %s\n' 'LINE process:' 'RUNNING (this prefix)'
  else
    printf '%-24s %s\n' 'LINE process:' 'not running'
  fi

  printf '\n'
  if (( failures == 0 )); then
    printf '%sRESULT: PASS%s\n' "$C_GREEN" "$C_RESET"
  else
    printf '%sRESULT: %d issue(s) found%s\n' "$C_YELLOW" "$failures" "$C_RESET"
    printf 'Try: line-linux repair\n'
  fi
  return "$failures"
}
