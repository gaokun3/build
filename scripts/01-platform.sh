#!/usr/bin/env bash
set -euo pipefail
REPO_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd)"
. "$REPO_DIR/build.env"
DISTRO="$1"
RUN_ID="$2"
case "$DISTRO" in
  ubuntu|debian) FORMAT=deb ;;
  fedora) FORMAT=rpm ;;
  arch) FORMAT=arch ;;
  *) echo "Unsupported distribution: $DISTRO" >&2; exit 2 ;;
esac
[[ "$RUN_ID" =~ ^[0-9]+$ ]] || { echo "A successful platform-package run ID is required" >&2; exit 2; }
WORKDIR="${WORKDIR:-$REPO_DIR/out}"
mkdir -p "$WORKDIR/platform-packages"
WORKDIR="$(cd -- "$WORKDIR" && pwd)"
TMP="$(mktemp -d "$WORKDIR/.platform.XXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
test "$(gh run view "$RUN_ID" -R gaokun3/packages --json conclusion --jq .conclusion)" = success
gh run download "$RUN_ID" -R gaokun3/packages --name "platform-$FORMAT" --dir "$TMP"
python3 "$REPO_DIR/scripts/platform-packages.py" check "$TMP" "$DISTRO" "$KERNEL_COMMIT" "$PLATFORM_FIRMWARE_COMMIT" "$PLATFORM_KERNEL_RELEASE" "$PLATFORM_FIRMWARE_VERSION" "$PLATFORM_SUPPORT_VERSION"
rm -rf -- "$WORKDIR/platform-packages/$FORMAT"
mv "$TMP" "$WORKDIR/platform-packages/$FORMAT"
echo "Verified platform packages: $WORKDIR/platform-packages/$FORMAT"
