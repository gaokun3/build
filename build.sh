#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
Usage:
  ./build.sh platform ubuntu|debian|fedora|arch RUN_ID
  sudo ./build.sh rootfs ubuntu|debian|fedora|arch gnome|kde
  sudo ./build.sh image ubuntu|debian|fedora|arch gnome|kde

Optional environment variables:
  PLATFORM_PACKAGES_DIR  Verified native package artifact directory (image stage)
  WORKDIR            Build output directory (default: ./out)
  CONTAINER_RUNTIME  Container CLI for Fedora rootfs (auto: docker or podman)
EOF
}

case "${1:-help}" in
  platform)
    [[ $# -eq 3 ]] || { usage >&2; exit 2; }
    exec bash "$REPO_DIR/scripts/01-platform.sh" "$2" "$3"
    ;;
  rootfs)
    [[ $# -eq 3 ]] || { usage >&2; exit 2; }
    exec bash "$REPO_DIR/scripts/02-rootfs.sh" "$2" "$3"
    ;;
  image)
    [[ $# -eq 3 ]] || { usage >&2; exit 2; }
    exec bash "$REPO_DIR/scripts/03-image.sh" "$2" "$3"
    ;;
  help|--help|-h)
    usage
    ;;
  *)
    echo "Unknown command: $1" >&2
    usage >&2
    exit 2
    ;;
esac
