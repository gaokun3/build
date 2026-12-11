#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
Usage:
  ./build.sh kernel
  sudo ./build.sh rootfs ubuntu|debian|fedora|arch gnome|kde
  sudo ./build.sh image ubuntu|debian|fedora|arch gnome|kde

Optional environment variables:
  PLATFORM_PACKAGES_DIR  Verified native package artifact directory (image stage)
  GAOKUN3_LEGACY_BUILD   Set to 1 only for the previous staged-kernel fallback
  WORKDIR            Build output directory (default: ./out)
  JOBS               Parallel make jobs for kernel build (default: nproc)
  CONTAINER_RUNTIME  Container CLI for Fedora rootfs (auto: docker or podman)
EOF
}

case "${1:-help}" in
  kernel)
    [[ $# -eq 1 ]] || { usage >&2; exit 2; }
    exec bash "$REPO_DIR/scripts/01-kernel.sh"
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
