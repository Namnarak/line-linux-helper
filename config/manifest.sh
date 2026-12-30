HELPER_VERSION="0.8.3"
SIGNING_PROFILE_VERSION="2"
FONT_PROFILE_VERSION="5"
CJK_PROFILE_VERSION="2"
GRAPHICS_PROFILE_VERSION="2"
NATIVE_PROFILE_VERSION="1"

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

# Color emoji (lib/emoji.sh). Twemoji Mozilla: emoji art by Twitter (CC-BY 4.0), font by Mozilla (Apache-2.0).
TWEMOJI_VERSION="0.7.0"
TWEMOJI_URL="https://github.com/mozilla/twemoji-colr/releases/download/v${TWEMOJI_VERSION}/Twemoji.Mozilla.ttf"
TWEMOJI_SHA256="6d90152ee0d29e82fe2a87793af5aa4b7ad13e6538360889e141e81ed299ee8e"
# Monochrome Noto Emoji supplies newer emoji glyphs missing from Twemoji Mozilla 0.7.0.
NOTO_EMOJI_VERSION="3.000"
NOTO_EMOJI_URL="https://raw.githubusercontent.com/google/fonts/a73b9ab0a5df191bcfed817159a903911ea7958a/ofl/notoemoji/NotoEmoji%5Bwght%5D.ttf"
NOTO_EMOJI_SHA256="bdc0f78a19e5e722ace494ca7e582e75d4c77c5be3cd6352e2251fea144f32ea"
# PyPI wheels, run through uv only when the host has no fontTools or Windows C compiler.
FONTTOOLS_WHEEL_URL="https://files.pythonhosted.org/packages/43/ef/3575cacafe63d7d78b639e815bb3637cd0a66c6365efc5aed636a92cdb12/fonttools-4.69.1-py3-none-any.whl"
FONTTOOLS_WHEEL_SHA256="20e9dfac71694d9eeae48bb53c877bdf43b914794d69a769940728a1929cc835"
ZIGLANG_WHEEL_URL="https://files.pythonhosted.org/packages/59/e3/2a34676370a11c36b7cd04ffb2439c1089c0530cf4b01408c77cf7f8d9c3/ziglang-0.17.1-py3-none-manylinux_2_12_x86_64.manylinux2010_x86_64.musllinux_1_1_x86_64.whl"
ZIGLANG_WHEEL_SHA256="ea6cc5d87b033cf0aedfbc8f9549a908cae6c50ac31f1698188fa48a74524b54"

# osslsigncode is built locally only when the distro does not provide it.
OSSLSIGNCODE_REPO="https://github.com/mtrojnar/osslsigncode.git"
OSSLSIGNCODE_TAG="2.14"
OSSLSIGNCODE_COMMIT="beec94e308d1a1e03ca17b05fe089d93c6303e90"
