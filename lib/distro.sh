#!/usr/bin/env bash

detect_distro() {
  [[ -r /etc/os-release ]] || die "Cannot detect distribution: /etc/os-release missing"
  # shellcheck disable=SC1091
  source /etc/os-release
  DISTRO_ID=${ID:-unknown}
  DISTRO_LIKE=${ID_LIKE:-}

  local distro_words=" $DISTRO_ID $DISTRO_LIKE "
  if [[ "$distro_words" == *" arch "* || "$distro_words" == *" cachyos "* || "$distro_words" == *" manjaro "* || "$distro_words" == *" endeavouros "* ]]; then
    DISTRO_FAMILY=arch
  elif [[ "$distro_words" == *" debian "* || "$distro_words" == *" ubuntu "* || "$distro_words" == *" linuxmint "* || "$distro_words" == *" pop "* ]]; then
    DISTRO_FAMILY=debian
  elif [[ "$distro_words" == *" fedora "* || "$distro_words" == *" rhel "* || "$distro_words" == *" nobara "* ]]; then
    DISTRO_FAMILY=fedora
  elif [[ "$distro_words" == *" opensuse "* || "$distro_words" == *" suse "* ]]; then
    DISTRO_FAMILY=opensuse
  else
    DISTRO_FAMILY=unknown
  fi
}

install_dependencies() {
  detect_distro
  info "Detected distro: ${PRETTY_NAME:-$DISTRO_ID} ($DISTRO_FAMILY)"
  [[ ${NO_PACKAGES:-0} == 1 ]] && { info "Skipping package installation (--no-packages)"; return 0; }

  if [[ -e /run/ostree-booted ]]; then
    warn "Immutable/OSTree system detected. Automatic host package installation is skipped."
    warn "Install required dependencies with your distro-supported method, then rerun with --no-packages."
    return 0
  fi

  case "$DISTRO_FAMILY" in
    arch)
      local -a arch_packages=(curl ca-certificates tar xz openssl winetricks cabextract unzip git cmake make gcc pkgconf fontconfig dbus ttf-dejavu)
      # zlib-ng-compat provides the zlib ABI on CachyOS and conflicts with
      # the separate zlib package. Preserve the installed provider.
      if pacman -Q zlib >/dev/null 2>&1; then
        info "Found zlib; keeping it"
      elif pacman -Q zlib-ng-compat >/dev/null 2>&1; then
        info "Found zlib-ng-compat; keeping it"
      else
        arch_packages+=(zlib)
      fi
      run as_root pacman -S --needed --noconfirm "${arch_packages[@]}"
      if ! run as_root pacman -S --needed --noconfirm noto-fonts ttf-liberation; then
        warn "Could not install noto-fonts automatically; Thai/UI fallback may look worse."
      fi
      ;;
    debian)
      run as_root apt-get update
      run as_root apt-get install -y curl ca-certificates tar xz-utils openssl winetricks cabextract unzip git cmake build-essential pkg-config libssl-dev zlib1g-dev libdbus-1-dev fontconfig fonts-dejavu-core
      if ! run as_root apt-get install -y fonts-noto-core fonts-liberation2; then
        warn "Could not install fonts-noto-core automatically; Thai/UI fallback may look worse."
      fi
      ;;
    fedora)
      run as_root dnf install -y curl ca-certificates tar xz openssl winetricks cabextract unzip git cmake gcc make pkgconf-pkg-config openssl-devel zlib-devel dbus-devel fontconfig dejavu-sans-fonts
      if ! run as_root dnf install -y google-noto-sans-fonts google-noto-sans-thai-fonts liberation-sans-fonts; then
        warn "Could not install Noto Sans/Thai automatically; Thai/UI fallback may look worse."
      fi
      ;;
    opensuse)
      run as_root zypper --non-interactive install curl ca-certificates tar xz openssl winetricks cabextract unzip git cmake gcc make pkg-config libopenssl-devel zlib-devel dbus-1-devel fontconfig dejavu-fonts
      if ! run as_root zypper --non-interactive install google-noto-fonts liberation-fonts; then
        warn "Could not install google-noto-fonts automatically; install a Noto Sans + Thai package manually if available."
      fi
      ;;
    *)
      warn "Unsupported package manager. Install these manually: curl tar xz openssl winetricks git cmake C compiler pkg-config fontconfig Noto/Liberation/DejaVu fonts OpenSSL+zlib development headers and libdbus-1 development files"
      ;;
  esac

  # Best-effort renderer diagnostics; package failure must not block LINE setup.
  if [[ ${DRY_RUN:-0} != 1 ]] && can_as_root; then
    case "$DISTRO_FAMILY" in
      arch) as_root pacman -S --needed --noconfirm mesa-utils >/dev/null 2>&1 || true ;;
      debian) as_root apt-get install -y mesa-utils >/dev/null 2>&1 || true ;;
      fedora) as_root dnf install -y glx-utils >/dev/null 2>&1 || true ;;
      opensuse) as_root zypper --non-interactive install Mesa-demo-x >/dev/null 2>&1 || true ;;
    esac
  fi
}
