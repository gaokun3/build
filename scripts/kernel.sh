#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build.env
. "$REPO_DIR/build.env"

WORKDIR="${WORKDIR:-$REPO_DIR/out}"
mkdir -p "$WORKDIR"
WORKDIR="$(cd -- "$WORKDIR" && pwd)"

KERN_SRC="${KERN_SRC:-$WORKDIR/src/linux}"
KERN_OUT="$WORKDIR/kernel/build"
KERN_STAGE="$WORKDIR/kernel/install"
JOBS="${JOBS:-$(nproc)}"

for cmd in git make; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required tool: $cmd" >&2; exit 1; }
done

if [[ ! "$KERNEL_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
  echo "KERNEL_COMMIT in build.env must be a 40-character commit SHA." >&2
  exit 1
fi

echo "==> Preparing kernel source ($KERNEL_COMMIT)"
if [[ ! -d "$KERN_SRC" ]]; then
  mkdir -p "$KERN_SRC"
  git -C "$KERN_SRC" init -q
  git -C "$KERN_SRC" remote add origin "$KERNEL_REPO"
  git -C "$KERN_SRC" fetch --depth=1 origin "$KERNEL_COMMIT"
  git -C "$KERN_SRC" checkout --detach FETCH_HEAD
else
  if [[ -n "$(git -C "$KERN_SRC" status --porcelain --untracked-files=normal)" ]]; then
    echo "Kernel checkout has local edits; refusing to overwrite: $KERN_SRC" >&2
    exit 1
  fi
  if [[ "$(git -C "$KERN_SRC" rev-parse HEAD)" != "$KERNEL_COMMIT" ]]; then
    git -C "$KERN_SRC" remote set-url origin "$KERNEL_REPO"
    git -C "$KERN_SRC" fetch --depth=1 origin "$KERNEL_COMMIT"
    git -C "$KERN_SRC" checkout --detach FETCH_HEAD
  fi
fi

if [[ ! -f "$KERN_SRC/arch/arm64/configs/$KERNEL_DEFCONFIG" ]]; then
  echo "Missing defconfig: $KERN_SRC/arch/arm64/configs/$KERNEL_DEFCONFIG" >&2
  exit 1
fi

if [[ "$(uname -m)" == "aarch64" ]]; then
  CROSS_COMPILE="${CROSS_COMPILE:-}"
else
  CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
fi

if [[ -d /usr/lib64/ccache ]]; then
  export PATH="/usr/lib64/ccache:$PATH"
elif [[ -d /usr/lib/ccache ]]; then
  export PATH="/usr/lib/ccache:$PATH"
fi

export CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ccache}"
export CCACHE_BASEDIR="${CCACHE_BASEDIR:-$WORKDIR}"
export CCACHE_NOHASHDIR="${CCACHE_NOHASHDIR:-true}"
export CCACHE_COMPILERCHECK="${CCACHE_COMPILERCHECK:-content}"

export ARCH=arm64
unset KCONFIG_CONFIG

echo "==> Building kernel ($KERNEL_DEFCONFIG, jobs=$JOBS)"
mkdir -p "$KERN_OUT"
make -C "$KERN_SRC" O="$KERN_OUT" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" "$KERNEL_DEFCONFIG"
make -C "$KERN_SRC" O="$KERN_OUT" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" olddefconfig
make -C "$KERN_SRC" O="$KERN_OUT" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" -j"$JOBS" Image modules dtbs

KREL="$(<"$KERN_OUT/include/config/kernel.release")"
DTB_SRC="$KERN_OUT/arch/arm64/boot/dts/$KERNEL_DTB"
if [[ ! -f "$DTB_SRC" ]]; then
  echo "Expected DTB not built: $DTB_SRC" >&2
  exit 1
fi

echo "==> Staging kernel artifacts ($KREL)"
rm -rf "$KERN_STAGE"
mkdir -p "$KERN_STAGE/boot" "$KERN_STAGE/usr/lib/linux-image-$KREL/$(dirname "$KERNEL_DTB")"

install -m 0644 "$KERN_OUT/arch/arm64/boot/Image" "$KERN_STAGE/boot/vmlinuz-$KREL"
install -m 0644 "$KERN_OUT/System.map" "$KERN_STAGE/boot/System.map-$KREL"
install -m 0644 "$KERN_OUT/.config" "$KERN_STAGE/boot/config-$KREL"
install -m 0644 "$DTB_SRC" "$KERN_STAGE/boot/dtb-$KREL"
install -m 0644 "$DTB_SRC" "$KERN_STAGE/usr/lib/linux-image-$KREL/$KERNEL_DTB"

MOD_TMP="$WORKDIR/kernel/modules-raw"
rm -rf "$MOD_TMP"
make -C "$KERN_SRC" O="$KERN_OUT" ARCH=arm64 CROSS_COMPILE="$CROSS_COMPILE" \
  INSTALL_MOD_PATH="$MOD_TMP" modules_install

mkdir -p "$KERN_STAGE/usr/lib"
mv "$MOD_TMP/lib/modules" "$KERN_STAGE/usr/lib/modules"
rm -rf "$MOD_TMP"
rm -f "$KERN_STAGE/usr/lib/modules/$KREL/build" "$KERN_STAGE/usr/lib/modules/$KREL/source"

printf '%s\n' "$KREL" > "$WORKDIR/kernel/kernelrelease"
printf '%s\n' "$KERNEL_COMMIT" > "$WORKDIR/kernel/commit"

echo "Kernel build complete:"
echo "  release: $KREL"
echo "  staged:  $KERN_STAGE"
