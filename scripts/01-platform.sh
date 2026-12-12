#!/usr/bin/env bash
set -euo pipefail
REPO_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd)"
. "$REPO_DIR/build.env"
DISTRO="$1"
case "$DISTRO" in
  ubuntu|debian) FORMAT=deb ;;
  fedora) FORMAT=rpm ;;
  arch) FORMAT=arch ;;
  *) echo "Unsupported distribution: $DISTRO" >&2; exit 2 ;;
esac
WORKDIR="${WORKDIR:-$REPO_DIR/out}"
DIR="$WORKDIR/platform-packages/$FORMAT"
python3 "$REPO_DIR/scripts/platform-packages.py" fetch "$DIR" "$DISTRO" \
  "$KERNEL_COMMIT" "$PLATFORM_FIRMWARE_COMMIT" "$PLATFORM_KERNEL_RELEASE" "$PLATFORM_FIRMWARE_VERSION" "$PLATFORM_SUPPORT_VERSION" \
  --release kernel "$PLATFORM_KERNEL_TAG" "$PLATFORM_KERNEL_MANIFEST_SHA256" \
  --release firmware "$PLATFORM_FIRMWARE_TAG" "$PLATFORM_FIRMWARE_MANIFEST_SHA256" \
  --release support "$PLATFORM_SUPPORT_TAG" "$PLATFORM_SUPPORT_MANIFEST_SHA256"
echo "Verified platform release packages: $DIR"
