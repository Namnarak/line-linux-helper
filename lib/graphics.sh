#!/usr/bin/env bash
# shellcheck disable=SC2034

# Set by configure_gl_wrapper. Host desktops with working Mesa keep these empty.
GL_WRAPPER=()
GL_ENV=()

# On non-NixOS desktops, use a nixGL-style wrapper when one is installed, or the
# Nix-packaged Mesa/libglvnd fallback supplied by the flake. Native NixOS and
# /run/opengl-driver hosts already have the right GL stack.
configure_gl_wrapper() {
  GL_WRAPPER=()
  GL_ENV=()
  if [[ ${LINE_HELPER_NO_NIXGL:-0} == 1 || -e /etc/NIXOS || -d /run/opengl-driver/lib/dri ]]; then
    return 0
  fi

  local candidate wrapper=''
  if [[ -n ${LINE_HELPER_GL_WRAPPER:-} ]] && command -v "$LINE_HELPER_GL_WRAPPER" >/dev/null 2>&1; then
    wrapper=$LINE_HELPER_GL_WRAPPER
  else
    for candidate in nixglhost nixGL nixGLNvidia nixGLMesa nixGLIntel; do
      if command -v "$candidate" >/dev/null 2>&1; then
        wrapper=$candidate
        break
      fi
    done
  fi
  if [[ -n $wrapper ]]; then
    GL_WRAPPER=("$wrapper")
    return 0
  fi

  [[ -n ${LINE_HELPER_NIX_MESA:-} && -d ${LINE_HELPER_NIX_MESA}/lib/dri ]] || return 0
  local mesa=$LINE_HELPER_NIX_MESA libglvnd=${LINE_HELPER_NIX_LIBGLVND:-}
  GL_ENV=(
    "LIBGL_DRIVERS_PATH=$mesa/lib/dri"
    "GBM_BACKENDS_PATH=$mesa/lib/gbm"
    "LIBVA_DRIVERS_PATH=$mesa/lib/dri"
  )
  if [[ -f "$mesa/share/glvnd/egl_vendor.d/50_mesa.json" ]]; then
    GL_ENV+=("__EGL_VENDOR_LIBRARY_FILENAMES=$mesa/share/glvnd/egl_vendor.d/50_mesa.json")
  fi
  if [[ -n $libglvnd && -d "$libglvnd/lib" ]]; then
    GL_ENV+=("LD_LIBRARY_PATH=$mesa/lib:$libglvnd/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}")
  fi
  local vk_icds='' icd
  for icd in "$mesa"/share/vulkan/icd.d/*.json; do
    if [[ -f $icd ]]; then
      vk_icds="${vk_icds:+$vk_icds:}$icd"
    fi
  done
  if [[ -n $vk_icds ]]; then
    GL_ENV+=("VK_DRIVER_FILES=$vk_icds")
  fi
}

# Per-application DLL overrides for LINE's helper processes under Wine 11.23.
# Each row is APP|DLL|MODE, where an empty MODE disables the DLL.
#   LineMediaPlayer.exe (photo and video viewer) aborts on every open with Wine's
#   builtin msvcp140_2.dll, which lacks __std_smf_cyl_bessel_i (Wine bug 56999).
#   The viewer ships the Microsoft C++ runtime, so prefer its own copies.
#   Qt in the viewer and in LineCall.exe (incoming-call pop-up) asks for a
#   DirectComposition swapchain that Wine's dcomp.dll cannot composite, and the
#   window stays white. Without dcomp.dll Qt falls back to a plain HWND swapchain.
LINE_APP_DLL_OVERRIDES=(
  'LineMediaPlayer.exe|msvcp140|native,builtin'
  'LineMediaPlayer.exe|msvcp140_1|native,builtin'
  'LineMediaPlayer.exe|msvcp140_2|native,builtin'
  'LineMediaPlayer.exe|vcruntime140|native,builtin'
  'LineMediaPlayer.exe|vcruntime140_1|native,builtin'
  'LineMediaPlayer.exe|dcomp|'
  'LineCall.exe|dcomp|'
)

apply_line_app_overrides() {
  local row app dll mode
  for row in "${LINE_APP_DLL_OVERRIDES[@]}"; do
    IFS='|' read -r app dll mode <<<"$row"
    "$RUNNER_BIN/wine" reg add "HKCU\\Software\\Wine\\AppDefaults\\$app\\DllOverrides" \
      /v "$dll" /t REG_SZ /d "$mode" /f >/dev/null
  done
}

graphics_marker_path() {
  printf '%s/.line-linux-graphics-profile-%s' "$PREFIX" "$GRAPHICS_PROFILE_VERSION"
}

apply_graphics_profile() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  wine_env
  validate_runtime_config
  if [[ ${DRY_RUN:-0} == 1 ]]; then
    info "Would configure WineD3D/OpenGL through X11/XWayland and LINE viewer/call DLL overrides"
    return 0
  fi
  log "Applying stable graphics profile: WineD3D/OpenGL via X11/XWayland"
  "$RUNNER_BIN/wine" reg add 'HKCU\Software\Wine\Direct3D' /v renderer /t REG_SZ /d "$WINED3D_RENDERER" /f >/dev/null
  apply_line_app_overrides
  touch "$(graphics_marker_path)"
}

graphics_profile_status() {
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  [[ -x "$RUNNER_BIN/wine" && -f "$PREFIX/system.reg" ]] || return 1
  [[ -f "$(graphics_marker_path)" ]] || return 1
  wine_env
  local actual
  actual=$(WINEPREFIX="$PREFIX" "$RUNNER_BIN/wine" reg query 'HKCU\Software\Wine\Direct3D' /v renderer 2>/dev/null | awk '/renderer/{print $NF}' | tr -d '\r' | tail -1)
  [[ "$actual" == "$WINED3D_RENDERER" ]]
}

host_gl_renderer() {
  command -v glxinfo >/dev/null 2>&1 || return 1
  [[ -n ${DISPLAY:-} ]] || return 1
  glxinfo -B 2>/dev/null | sed -n 's/^[[:space:]]*OpenGL renderer string:[[:space:]]*//p' | head -1
}

graphics_doctor() {
  local failures=0 renderer=''
  printf '%sGraphics diagnostics%s\n\n' "$C_BOLD" "$C_RESET"
  printf '%-26s %s\n' 'Desktop session:' "${XDG_SESSION_TYPE:-unknown}"
  printf '%-26s %s\n' 'DISPLAY:' "${DISPLAY:-none}"
  printf '%-26s %s\n' 'Managed display:' "$DISPLAY_BACKEND"
  printf '%-26s %s\n' 'Managed graphics:' "$GRAPHICS_BACKEND"
  printf '%-26s %s\n' 'WineD3D renderer:' "$WINED3D_RENDERER"
  if [[ -z ${DISPLAY:-} ]]; then
    printf '%-26s %s\n' 'X11/XWayland:' 'UNAVAILABLE'
    failures=$((failures + 1))
  else
    printf '%-26s %s\n' 'X11/XWayland:' 'available'
  fi
  renderer=$(host_gl_renderer 2>/dev/null || true)
  if [[ -n "$renderer" ]]; then
    printf '%-26s %s\n' 'Host OpenGL renderer:' "$renderer"
    case "${renderer,,}" in
      *llvmpipe*|*softpipe*|*swrast*)
        printf '%-26s %s\n' 'Hardware acceleration:' 'NO (software renderer)'
        failures=$((failures + 1))
        ;;
      *) printf '%-26s %s\n' 'Hardware acceleration:' 'appears available' ;;
    esac
  else
    printf '%-26s %s\n' 'Host OpenGL renderer:' 'UNKNOWN (install mesa-utils for diagnostics)'
  fi
  RUNNER_BIN="$RUNNERS_HOME/$RUNNER_NAME/bin"
  if [[ -x "$RUNNER_BIN/wine" ]]; then
    if check_runner_dependencies; then
      printf '%-26s %s\n' 'Wine host libraries:' 'OK'
    else
      printf '%-26s %s\n' 'Wine host libraries:' 'MISSING'
      failures=$((failures + 1))
    fi
  else
    printf '%-26s %s\n' 'Wine host libraries:' 'runner missing'
    failures=$((failures + 1))
  fi
  if [[ -f "$PREFIX/system.reg" ]]; then
    if graphics_profile_status; then
      printf '%-26s %s\n' 'Prefix graphics profile:' 'OK'
    else
      printf '%-26s %s\n' 'Prefix graphics profile:' 'MISSING / REPAIR NEEDED'
      failures=$((failures + 1))
    fi
  fi
  printf '\n'
  if (( failures == 0 )); then
    printf '%sRESULT: PASS%s\n' "$C_GREEN" "$C_RESET"
  else
    printf '%sRESULT: %d graphics issue(s)%s\n' "$C_YELLOW" "$failures" "$C_RESET"
  fi
  return "$failures"
}