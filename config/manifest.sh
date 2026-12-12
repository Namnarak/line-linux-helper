HELPER_VERSION="0.4.0"
SIGNING_PROFILE_VERSION="2"
FONT_PROFILE_VERSION="3"
CJK_PROFILE_VERSION="2"
GRAPHICS_PROFILE_VERSION="2"

# Pinned stable Wine Staging runtime; update only after desktop compatibility testing.
RUNTIME_FAMILY="wine-staging"
RUNNER_NAME="wine-11.23-staging-amd64-wow64"
RUNNER_VERSION="11.23"
RUNNER_URL="https://github.com/Kron4ek/Wine-Builds/releases/download/11.23/wine-11.23-staging-amd64-wow64.tar.xz"
RUNNER_SHA256="fc14d129e6c8944b2f0bfe92740ca114ddfd4c6c4b513703fb7eff6b050fcfc8"

# Conservative graphics profile: X11/XWayland + WineD3D + OpenGL.
DISPLAY_BACKEND_DEFAULT="xwayland"
GRAPHICS_BACKEND_DEFAULT="wined3d"
WINED3D_RENDERER_DEFAULT="gl"

# Official LINE bootstrap installer. No LINE binary is stored in this repository.
LINE_INSTALLER_URL="https://desktop.line-scdn.net/win/new/LineInst.exe"
LINE_ALLOWED_HOST_SUFFIX="line-scdn.net"

# Optional LINE Seed Sans TH UI font (--ui-font line-seed), from LINE's own font site.
LINE_SEED_TH_URL="https://seed.line.me/src/images/fonts/LINE_Seed_Sans_TH.zip"
LINE_SEED_TH_SHA256="9ec666c8b0a325bb24c749cc17bee8dd76ab718a5ca78f8a22930d3d4a60778d"
LINE_SEED_TH_TTF_DIR="LINE_Seed_Sans_TH_V1.003/Desktop/TTF"

# osslsigncode is built locally only when the distro does not provide it.
OSSLSIGNCODE_REPO="https://github.com/mtrojnar/osslsigncode.git"
OSSLSIGNCODE_TAG="2.14"
OSSLSIGNCODE_COMMIT="beec94e308d1a1e03ca17b05fe089d93c6303e90"
