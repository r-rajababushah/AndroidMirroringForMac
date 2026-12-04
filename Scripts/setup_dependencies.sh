#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor/scrcpy"
VERSION="5.0.1"

mkdir -p "$VENDOR_DIR/macos-x86_64" "$VENDOR_DIR/upstream-src"

echo "Downloading pinned scrcpy v$VERSION release assets and checksums..."
curl -sSL -o "$VENDOR_DIR/SHA256SUMS.txt" "https://github.com/Genymobile/scrcpy/releases/download/v${VERSION}/SHA256SUMS.txt"
curl -sSL -o "$VENDOR_DIR/scrcpy-macos-x86_64-v${VERSION}.tar.gz" "https://github.com/Genymobile/scrcpy/releases/download/v${VERSION}/scrcpy-macos-x86_64-v${VERSION}.tar.gz"
curl -sSL -o "$VENDOR_DIR/scrcpy-server-v${VERSION}" "https://github.com/Genymobile/scrcpy/releases/download/v${VERSION}/scrcpy-server-v${VERSION}"
curl -sSL -o "$VENDOR_DIR/scrcpy-src-v${VERSION}.tar.gz" "https://github.com/Genymobile/scrcpy/archive/refs/tags/v${VERSION}.tar.gz"

echo "Verifying SHA-256 checksums against upstream SHA256SUMS.txt..."
(
    cd "$VENDOR_DIR"
    grep -E "scrcpy-macos-x86_64-v${VERSION}.tar.gz|scrcpy-server-v${VERSION}" SHA256SUMS.txt | shasum -a 256 -c -
)

echo "Extracting pinned binaries and upstream source..."
tar -xzf "$VENDOR_DIR/scrcpy-macos-x86_64-v${VERSION}.tar.gz" -C "$VENDOR_DIR/macos-x86_64" --strip-components=1
tar -xzf "$VENDOR_DIR/scrcpy-src-v${VERSION}.tar.gz" -C "$VENDOR_DIR/upstream-src" --strip-components=1

echo "Done! Verified dependencies installed under $VENDOR_DIR"
ls -lh "$VENDOR_DIR/macos-x86_64/adb" "$VENDOR_DIR/macos-x86_64/scrcpy" "$VENDOR_DIR/macos-x86_64/scrcpy-server"
