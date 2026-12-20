#!/usr/bin/env bash
# Builds the Linux x64/arm64 release of VideoCompressor into
# dist/linux/VideoCompressor and archives it as
# dist/VideoCompressor-linux-<arch>.tar.gz.
#
# Usage:
#   tools/build_linux.sh
#
# Requirements:
# Ubuntu/Debian:
#   sudo apt-get install -y clang cmake ninja-build pkg-config curl \
#     libgtk-3-dev liblzma-dev libepoxy-dev libmpv-dev mpv \
#     libayatana-appindicator3-dev libkeybinder-3.0-dev
# Fedora:
#   sudo dnf install -y clang cmake ninja-build pkgconf-pkg-config curl \
#     gtk3-devel xz-devel libepoxy-devel mpv-devel \
#     libayatana-appindicator-gtk3-devel keybinder3-devel
# plus Flutter stable with Linux desktop support, and FFmpeg/ffprobe/libmpv
# at runtime.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ "$(uname -s)" != "Linux" ]; then
    echo "This script must be run on Linux (use tools\\build_windows.ps1 on Windows)." >&2
    exit 1
fi

# Versioning: VERSION is the single source of truth; pubspec.yaml carries
# version+build. Refuse to build if they drifted apart.
if [ -f "$ROOT/VERSION" ] && [ -f "$ROOT/pubspec.yaml" ]; then
    RELEASE_VERSION="$(tr -d '\r\n' < "$ROOT/VERSION")"
    ESCAPED_VERSION="$(printf '%s' "$RELEASE_VERSION" | sed 's/[.[\*^$()+?{}|]/\\&/g')"
    if ! grep -Eq "^version:[[:space:]]*${ESCAPED_VERSION}\+[0-9]+[[:space:]]*$" "$ROOT/pubspec.yaml"; then
        echo "Version mismatch: VERSION=$RELEASE_VERSION but pubspec.yaml differs. Run tools\\bump_version.ps1 first (or update both by hand)." >&2
        exit 1
    fi
    echo "Building VideoCompressor $RELEASE_VERSION"
fi

if ! command -v flutter >/dev/null 2>&1; then
    echo "Flutter is not in PATH. Install Flutter stable and add its bin directory to PATH." >&2
    exit 1
fi

MISSING=()
for cmd in clang cmake ninja pkg-config; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        MISSING+=("$cmd")
    fi
done
if command -v pkg-config >/dev/null 2>&1; then
    for mod in gtk+-3.0 epoxy mpv keybinder-3.0; do
        if ! pkg-config --exists "$mod"; then
            MISSING+=("pkg-config:$mod")
        fi
    done
    if ! pkg-config --exists ayatana-appindicator3-0.1 && ! pkg-config --exists appindicator3-0.1; then
        MISSING+=("pkg-config:ayatana-appindicator3-0.1")
    fi
fi

if [ "${#MISSING[@]}" -gt 0 ]; then
    echo "Missing Linux build dependencies: ${MISSING[*]}" >&2
    echo "" >&2
    DISTRO_ID=""
    DISTRO_LIKE=""
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        DISTRO_ID="${ID:-}"
        DISTRO_LIKE="${ID_LIKE:-}"
    fi
    print_ubuntu_deps() {
        echo "On Ubuntu/Debian install them with:" >&2
        echo "  sudo apt-get update" >&2
        echo "  sudo apt-get install -y clang cmake ninja-build pkg-config curl \\" >&2
        echo "    libgtk-3-dev liblzma-dev libepoxy-dev libmpv-dev mpv \\" >&2
        echo "    libayatana-appindicator3-dev libkeybinder-3.0-dev" >&2
    }
    print_fedora_deps() {
        echo "On Fedora install them with:" >&2
        echo "  sudo dnf install -y clang cmake ninja-build pkgconf-pkg-config curl \\" >&2
        echo "    gtk3-devel xz-devel libepoxy-devel mpv-devel \\" >&2
        echo "    libayatana-appindicator-gtk3-devel keybinder3-devel" >&2
    }
    case " $DISTRO_ID $DISTRO_LIKE " in
        *" fedora "*|*" rhel "*|*" centos "*)
            print_fedora_deps
            ;;
        *" debian "*|*" ubuntu "*)
            print_ubuntu_deps
            ;;
        *)
            print_ubuntu_deps
            echo "" >&2
            print_fedora_deps
            ;;
    esac
    exit 1
fi

cd "$ROOT"
flutter config --enable-linux-desktop >/dev/null
flutter pub get
flutter build linux --release

BUNDLE_EXE="$(find "$ROOT/build/linux" -type f -name videocompressor -path '*/release/bundle/videocompressor' | head -n 1 || true)"
if [ -z "$BUNDLE_EXE" ] || [ ! -x "$BUNDLE_EXE" ]; then
    echo "Build output not found under build/linux/*/release/bundle/" >&2
    exit 1
fi
BUNDLE_DIR="$(dirname "$BUNDLE_EXE")"

# Fetch/verify the official Linux yt-dlp executable (cached in tools/bin).
bash "$ROOT/tools/fetch_ytdlp_linux.sh"

case "$(uname -m)" in
    x86_64|amd64) ARCH_LABEL="x64" ;;
    aarch64|arm64) ARCH_LABEL="arm64" ;;
    *) ARCH_LABEL="$(uname -m)" ;;
esac

DEST="$ROOT/dist/linux/VideoCompressor"
if [ -e "$DEST" ]; then
    rm -rf "$DEST"
fi
mkdir -p "$(dirname "$DEST")"
cp -a "$BUNDLE_DIR" "$DEST"

# Bundle the official yt-dlp Linux binary next to the app (as "yt-dlp").
cp -a "$ROOT/tools/bin/yt-dlp" "$DEST/yt-dlp"
chmod +x "$DEST/yt-dlp"
chmod +x "$DEST/videocompressor"

# Bundle the user-facing README files (English/Russian). Main repo READMEs are
# developer docs and are intentionally not shipped.
for doc in README_USER.md README_USER_RU.md; do
    if [ -f "$ROOT/tools/$doc" ]; then
        cp -f "$ROOT/tools/$doc" "$DEST/$doc"
    fi
done

ARCHIVE="$ROOT/dist/VideoCompressor-linux-$ARCH_LABEL.tar.gz"
if [ -e "$ARCHIVE" ]; then
    rm -f "$ARCHIVE"
fi
tar -C "$ROOT/dist/linux" -czf "$ARCHIVE" VideoCompressor

echo "Archive: $ARCHIVE"
echo "Portable app: $DEST/videocompressor"
echo "Runtime dependencies: ffmpeg, ffprobe, system libmpv/mpv (and AppIndicator/keybinder for tray/hotkey)."
