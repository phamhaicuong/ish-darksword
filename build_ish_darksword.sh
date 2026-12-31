#!/usr/bin/env bash
set -euo pipefail

# Build setup script for macOS + Xcode
# Combines ish-app/ish with DarkSword kexploit Objective-C sources.

WORKDIR="${1:-$HOME/ish-darksword-build}"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is required on macOS." >&2
  exit 1
fi

echo "[1/4] Installing iSH build dependencies..."
brew install llvm libarchive meson ninja python3

echo "[2/4] Cloning iSH with submodules..."
if [ ! -d "ish" ]; then
  git clone --recursive https://github.com/ish-app/ish.git
fi

echo "[3/4] Cloning DarkSword kexploit reference..."
if [ ! -d "darksword_kexploit2" ]; then
  git clone https://github.com/Martinvlba/darksword_kexploit2.git || true
fi

echo "[4/4] Next steps in Xcode:"
cat <<'EOF'
1. Copy ios/DarkSwordBridge.{h,m} and ish-patch/ish_darksword_dev.h into ish/app/.
2. Add darksword_kexploit2/*.m, *.c, *.h into the iSH Xcode target (Build Phases -> Compile Sources).
3. Register /dev/darksword in ish/fs/dev.c using ds_host_* callbacks.
4. Edit ish/app/iSH.xcconfig -> set ROOT_BUNDLE_IDENTIFIER to your own unique ID.
5. Open ish/iSH.xcodeproj, select your Apple Team ID, and build for your iOS device.
6. Inside iSH Alpine shell:
   apk add gcc musl-dev
   gcc dsctl.c -o /usr/local/bin/dsctl
   dsctl status
EOF
