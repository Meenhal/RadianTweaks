#!/bin/sh
# Builds RadianTweaks from this folder and puts it into Radian. Run it again any time to update or repair.
set -eu
cd "$(dirname "$0")"
die() { echo "$1" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "Don't use sudo. RadianTweaks installs into your own account."
[ "$(uname -m)" = arm64 ] || die "RadianTweaks needs a Mac with Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 27 ] || die "RadianTweaks needs macOS 27 or later."
xcode-select -p >/dev/null 2>&1 || die "RadianTweaks needs Apple's developer tools. Run xcode-select --install, then try again."
[ -d "${RADIANPATCH_APP:-/Applications/Radian.app}" ] || [ -d "$HOME/Applications/Radian.app" ] || die "Radian isn't installed."

echo "Building RadianTweaks..."
make -s -j4
command=
if command -v cargo >/dev/null; then
    cargo build --release --quiet --manifest-path cli/Cargo.toml && command=cli/target/release/radiantweaks
fi
[ -n "$command" ] || echo "Skipping the radiantweaks command, which needs a recent Rust (https://rustup.rs). Settings works without it."

home="${RADIANPATCH_HOME:-$HOME/Library/Application Support/RadianTweaks}"
mkdir -p "$home/bin"
# Renamed into place, so an open Radian keeps the add-on it has loaded.
put() { cp "$1" "$home/.new" && mv -f "$home/.new" "$home/$2"; }
put build/RadianTweaks.dylib RadianTweaks.dylib
put build/patches.json patches.json
put build/radianpatch bin/radianpatch
put build/safari-passkey bin/safari-passkey
[ -z "$command" ] || put "$command" bin/radiantweaks
rm -rf "$home/release.plist" "$home/staged"  # this is a build from source now
xattr -dr com.apple.quarantine "$home" 2>/dev/null || true

if [ -n "$command" ]; then
    if [ -n "${RADIANTWEAKS_LINK_DIR:-}" ]; then links=$RADIANTWEAKS_LINK_DIR
    elif [ -w /opt/homebrew/bin ]; then links=/opt/homebrew/bin
    else links="$HOME/.local/bin"; fi
    mkdir -p "$links"
    if [ -L "$links/radiantweaks" ] || [ ! -e "$links/radiantweaks" ]; then ln -sfh "$home/bin/radiantweaks" "$links/radiantweaks"; fi
    case ":$PATH:" in *":$links:"*) ;; *) echo "Add $links to your PATH to run radiantweaks." ;; esac
fi

"$home/bin/radianpatch" install
