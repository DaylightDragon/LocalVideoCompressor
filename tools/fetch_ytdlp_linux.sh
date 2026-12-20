#!/usr/bin/env bash
# Downloads the official yt-dlp standalone Linux binary used for YouTube/Shorts
# sources into tools/bin/yt-dlp and verifies its SHA-256 against the
# SHA2-256SUMS asset from the same official GitHub release.
#
# Source (official project): https://github.com/yt-dlp/yt-dlp
# License: Unlicense (public domain).
#
# Usage:
#   tools/fetch_ytdlp_linux.sh [--force]
# Environment:
#   YTDLP_VERSION=2026.12.12   release tag to download

set -euo pipefail

FORCE=0
for arg in "$@"; do
    case "$arg" in
        --force|-f) FORCE=1 ;;
        -h|--help)
            sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 2
            ;;
    esac
done

VERSION="${YTDLP_VERSION:-2026.12.12}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="$ROOT/tools/bin"
TARGET="$BIN_DIR/yt-dlp"

ARCH="$(uname -m)"
case "$ARCH" in
    x86_64|amd64)
        ASSET="yt-dlp_linux"
        ;;
    aarch64|arm64)
        ASSET="yt-dlp_linux_aarch64"
        ;;
    *)
        echo "Unsupported Linux architecture for bundled yt-dlp: $ARCH" >&2
        echo "Install yt-dlp manually (e.g. pipx install yt-dlp) and put it in PATH or set ytDlpPath in config.json." >&2
        exit 1
        ;;
esac

if [ -x "$TARGET" ] && [ "$FORCE" -ne 1 ]; then
    echo "yt-dlp already present: $TARGET"
    exit 0
fi

for cmd in curl sha256sum awk; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Missing required command: $cmd" >&2
        exit 1
    fi
done

mkdir -p "$BIN_DIR"
TMP_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

BASE_URL="https://github.com/yt-dlp/yt-dlp/releases/download/$VERSION"
echo "Downloading yt-dlp $VERSION ($ASSET) from official GitHub releases..."
curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 \
    -o "$TMP_DIR/$ASSET" "$BASE_URL/$ASSET"
curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 \
    -o "$TMP_DIR/SHA2-256SUMS" "$BASE_URL/SHA2-256SUMS"

EXPECTED="$(
    awk -v name="$ASSET" '{
        file = $2
        sub(/^\*/, "", file)
        if (file == name) { print tolower($1); exit }
    }' "$TMP_DIR/SHA2-256SUMS"
)"
if [ -z "$EXPECTED" ]; then
    echo "Checksum for $ASSET not found in SHA2-256SUMS" >&2
    exit 1
fi
ACTUAL="$(sha256sum "$TMP_DIR/$ASSET" | awk '{ print tolower($1) }')"
if [ "${#EXPECTED}" -ne 64 ] || [ "$ACTUAL" != "$EXPECTED" ]; then
    echo "SHA-256 mismatch for $ASSET (expected $EXPECTED, got $ACTUAL)" >&2
    exit 1
fi
echo "SHA-256 verified: $ACTUAL"

chmod +x "$TMP_DIR/$ASSET"
mv -f "$TMP_DIR/$ASSET" "$TARGET"

VERSION_OUT="$("$TARGET" --version 2>&1 | tr -d '\r')"
echo "yt-dlp ready: $TARGET ($VERSION_OUT)"
