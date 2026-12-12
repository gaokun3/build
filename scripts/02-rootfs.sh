#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build.env
. "$REPO_DIR/build.env"

DISTRO="${1:-}"
DESKTOP="${2:-}"

if [[ ( "$DISTRO" != "ubuntu" && "$DISTRO" != "debian" && "$DISTRO" != "fedora" && "$DISTRO" != "arch" ) || ( "$DESKTOP" != "gnome" && "$DESKTOP" != "kde" ) ]]; then
  echo "Supported targets: ubuntu|debian|fedora|arch with gnome|kde (got: '$DISTRO' '$DESKTOP')." >&2
  exit 2
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "Please run as root: sudo ./build.sh rootfs $DISTRO $DESKTOP" >&2
  exit 1
fi

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "aarch64" ]]; then
  echo "Rootfs build requires an ARM64 Linux host (detected: $(uname -s)/$(uname -m))." >&2
  exit 1
fi

for cmd in curl sha256sum tar mount umount chroot; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required tool: $cmd" >&2; exit 1; }
done

if [[ "$DISTRO" == "debian" ]]; then
  command -v debootstrap >/dev/null 2>&1 || { echo "Missing required tool: debootstrap" >&2; exit 1; }
fi

if [[ "$DISTRO" == "fedora" ]]; then
  if [[ -z "${CONTAINER_RUNTIME:-}" ]]; then
    if command -v docker >/dev/null 2>&1; then
      CONTAINER_RUNTIME="docker"
    elif command -v podman >/dev/null 2>&1; then
      CONTAINER_RUNTIME="podman"
    else
      echo "Fedora rootfs build requires docker or podman (set CONTAINER_RUNTIME to override)." >&2
      exit 1
    fi
  else
    command -v "$CONTAINER_RUNTIME" >/dev/null 2>&1 || { echo "Missing container runtime: $CONTAINER_RUNTIME" >&2; exit 1; }
  fi
fi

PKG_LIST="$REPO_DIR/packages/$DISTRO/$DESKTOP.txt"
if [[ ! -f "$PKG_LIST" ]]; then
  echo "Package list not found: $PKG_LIST" >&2
  exit 1
fi

PACKAGES=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%%#*}"
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  [[ -n "$line" ]] && PACKAGES+=("$line")
done < "$PKG_LIST"

if [[ ${#PACKAGES[@]} -eq 0 ]]; then
  echo "Package list is empty: $PKG_LIST" >&2
  exit 1
fi

WORKDIR="${WORKDIR:-$REPO_DIR/out}"
mkdir -p "$WORKDIR/cache" "$WORKDIR/rootfs"
WORKDIR="$(cd -- "$WORKDIR" && pwd)"

ROOTFS_DIR="$WORKDIR/rootfs/${DISTRO}-${DESKTOP}"

case "$DISTRO" in
  ubuntu) PACKAGES_SHA256="$PACKAGES_SHA256_UBUNTU" ;;
  debian) PACKAGES_SHA256="$PACKAGES_SHA256_DEBIAN" ;;
  fedora) PACKAGES_SHA256="$PACKAGES_SHA256_FEDORA" ;;
  arch)   PACKAGES_SHA256="$PACKAGES_SHA256_ARCH" ;;
esac

GAOKUN_PKGS_TAR="$WORKDIR/cache/gaokun3-packages-${DISTRO}-${PACKAGES_RELEASE}.tar.gz"
GAOKUN_PKGS_URL="${PACKAGES_BASE_URL}/gaokun3-packages-${DISTRO}-arm64.tar.gz"
echo "==> Fetching Gaokun3 userspace packages (${DISTRO}, ${PACKAGES_RELEASE})"
if [[ ! -f "$GAOKUN_PKGS_TAR" ]] || ! printf '%s  %s\n' "$PACKAGES_SHA256" "$GAOKUN_PKGS_TAR" | sha256sum -c - >/dev/null 2>&1; then
  rm -f "$GAOKUN_PKGS_TAR"
  curl -fsSL --retry 3 -o "$GAOKUN_PKGS_TAR" "$GAOKUN_PKGS_URL"
fi
printf '%s  %s\n' "$PACKAGES_SHA256" "$GAOKUN_PKGS_TAR" | sha256sum -c -

GAOKUN_PKGS_DIR="$WORKDIR/cache/gaokun3-packages-${DISTRO}-${PACKAGES_RELEASE}"
rm -rf "$GAOKUN_PKGS_DIR"
mkdir -p "$GAOKUN_PKGS_DIR"
tar -xzf "$GAOKUN_PKGS_TAR" -C "$GAOKUN_PKGS_DIR"
(
  cd "$GAOKUN_PKGS_DIR"
  sha256sum -c SHA256SUMS >/dev/null
)

# Install the standalone board profile in the same native package transaction.
case "$DISTRO" in
  ubuntu|debian) SENSOR_PKG="gaokun3-sensors-config_${SENSORS_CONFIG_VERSION}-1_all.deb" ;;
  fedora) SENSOR_PKG="gaokun3-sensors-config-${SENSORS_CONFIG_VERSION}-1.noarch.rpm" ;;
  arch) SENSOR_PKG="gaokun3-sensors-config-${SENSORS_CONFIG_VERSION}-1-any.pkg.tar.zst" ;;
esac
SENSOR_SHA_VAR="SENSORS_CONFIG_SHA256_${DISTRO^^}"
SENSOR_SHA="${!SENSOR_SHA_VAR}"
SENSOR_ASSET="$WORKDIR/cache/$SENSOR_PKG"
echo "==> Fetching the board sensor package ($SENSORS_CONFIG_RELEASE)"
if [[ ! -f "$SENSOR_ASSET" ]] || ! printf '%s  %s\n' "$SENSOR_SHA" "$SENSOR_ASSET" | sha256sum -c - >/dev/null 2>&1; then
  rm -f "$SENSOR_ASSET"
  curl -fsSL --retry 3 -o "$SENSOR_ASSET" "$SENSORS_CONFIG_BASE_URL/$SENSOR_PKG"
fi
printf '%s  %s\n' "$SENSOR_SHA" "$SENSOR_ASSET" | sha256sum -c -
install -m0644 "$SENSOR_ASSET" "$GAOKUN_PKGS_DIR/$SENSOR_PKG"

record_sensor_config() {
  local gaokun_root="$ROOTFS_DIR/usr/share/gaokun3"
  [[ -f "$ROOTFS_DIR/usr/lib/systemd/system/hexagonrpcd.service.d/gaokun3.conf" &&
     -f "$ROOTFS_DIR/usr/lib/udev/rules.d/99-gaokun3-sensors.rules" &&
     -f "$gaokun_root/hexagonrpcd-root/sensors/registry/registry" ]] || {
    echo "The installed sensor package is missing required board files." >&2
    exit 1
  }
  printf '%s\n' "$SENSOR_SHA" > "$gaokun_root/sensors-config.build-sha256"
}

if [[ -d "$ROOTFS_DIR" ]] && grep -Fq " $ROOTFS_DIR" /proc/mounts; then
  echo "Refusing to wipe rootfs with active mounts: $ROOTFS_DIR" >&2
  exit 1
fi

rm -rf "$ROOTFS_DIR"
mkdir -p "$ROOTFS_DIR"

case "$DISTRO" in
  ubuntu)
    BASE_TAR="$WORKDIR/cache/ubuntu-base-${UBUNTU_VERSION}-base-arm64.tar.gz"
    echo "==> Fetching Ubuntu Base ${UBUNTU_VERSION} ARM64"
    if [[ ! -f "$BASE_TAR" ]] || ! printf '%s  %s\n' "$UBUNTU_BASE_SHA256" "$BASE_TAR" | sha256sum -c - >/dev/null 2>&1; then
      rm -f "$BASE_TAR"
      curl -fsSL -o "$BASE_TAR" "$UBUNTU_BASE_URL"
    fi
    printf '%s  %s\n' "$UBUNTU_BASE_SHA256" "$BASE_TAR" | sha256sum -c -

    echo "==> Extracting base rootfs into $ROOTFS_DIR"
    tar --numeric-owner -xzf "$BASE_TAR" -C "$ROOTFS_DIR"

    # Ubuntu Base strips .mo files from newly installed packages by default.
    sed -i '\|^path-exclude=/usr/share/locale/\*/LC_MESSAGES/\*\.mo$|d' \
      "$ROOTFS_DIR/etc/dpkg/dpkg.cfg.d/excludes"
    ;;
  debian)
    DEBIAN_KEYRING="/usr/share/keyrings/debian-archive-keyring.gpg"
    [[ -r "$DEBIAN_KEYRING" ]] || { echo "Missing Debian keyring: $DEBIAN_KEYRING" >&2; exit 1; }
    DEBIAN_SCRIPT=""
    if [[ ! -e "/usr/share/debootstrap/scripts/$DEBIAN_SUITE" ]]; then
      DEBIAN_SCRIPT="/usr/share/debootstrap/scripts/sid"
    fi
    echo "==> Bootstrapping Debian ${DEBIAN_VERSION} (${DEBIAN_SUITE}) ARM64 into $ROOTFS_DIR"
    debootstrap --arch=arm64 --variant=minbase --keyring="$DEBIAN_KEYRING" \
      "$DEBIAN_SUITE" "$ROOTFS_DIR" "$DEBIAN_MIRROR" ${DEBIAN_SCRIPT:+"$DEBIAN_SCRIPT"}
    ;;
  fedora)
    DNF_CACHE="$WORKDIR/cache/dnf-fedora-${FEDORA_VERSION}"
    mkdir -p "$DNF_CACHE"
    echo "==> Installing Fedora ${FEDORA_VERSION} packages via $CONTAINER_RUNTIME ($FEDORA_CONTAINER, ${#PACKAGES[@]} entries)"
    "$CONTAINER_RUNTIME" run --rm --privileged \
      -v "$ROOTFS_DIR:/target" \
      -v "$DNF_CACHE:/dnf-cache" \
      -v "$GAOKUN_PKGS_DIR:/gaokun3-pkgs:ro" \
      "$FEDORA_CONTAINER" \
      bash -euo pipefail -c '
        # Remove container-only language/doc limits before installing a full desktop rootfs.
        rm -f /etc/rpm/macros.image-language-conf
        dnf5 \
          --installroot=/target \
          --releasever="$1" \
          --use-host-config \
          --setopt=cachedir=/dnf-cache \
          --setopt=keepcache=True \
          --setopt=tsflags= \
          --setopt=group_package_types=mandatory \
          --setopt=install_weak_deps=True \
          --exclude=kernel,kernel-core,kernel-modules,kernel-modules-core \
          -y install "${@:2}"
        dnf5 \
          --installroot=/target \
          --releasever="$1" \
          --use-host-config \
          --setopt=cachedir=/dnf-cache \
          --setopt=keepcache=True \
          --setopt=tsflags= \
          -y install /gaokun3-pkgs/*.rpm
      ' -- "$FEDORA_VERSION" "${PACKAGES[@]}"

    rm -f "$ROOTFS_DIR/etc/resolv.conf"
    if [[ -f "$ROOTFS_DIR/usr/lib/systemd/system/systemd-resolved.service" ]]; then
      ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
    fi
    record_sensor_config
    echo "Rootfs build complete: $ROOTFS_DIR"
    exit 0
    ;;
  arch)
    ARCH_TAR="$WORKDIR/cache/$(basename -- "$ARCH_BOOTSTRAP_URL")"
    ARCH_BOOT="$WORKDIR/cache/arch-bootstrap"
    PACMAN_CACHE="$WORKDIR/cache/pacman-arch"
    mkdir -p "$PACMAN_CACHE"

    # Refresh the rolling bootstrap over HTTPS; never reuse an older HTTP download.
    echo "==> Fetching Arch Linux ARM bootstrap rootfs"
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 -o "$ARCH_TAR.part" "$ARCH_BOOTSTRAP_URL"
    mv -f "$ARCH_TAR.part" "$ARCH_TAR"
    if [[ -d "$ARCH_BOOT" ]] && grep -Fq " $ARCH_BOOT" /proc/mounts; then
      echo "Refusing to replace bootstrap with active mounts: $ARCH_BOOT" >&2
      exit 1
    fi
    echo "==> Extracting Arch Linux ARM bootstrapper into $ARCH_BOOT"
    rm -rf "$ARCH_BOOT"
    mkdir -p "$ARCH_BOOT"
    if command -v bsdtar >/dev/null 2>&1; then
      bsdtar -xpf "$ARCH_TAR" -C "$ARCH_BOOT"
    else
      tar --numeric-owner -xzf "$ARCH_TAR" -C "$ARCH_BOOT"
    fi

    cleanup_arch() {
      set +e
      umount "$ARCH_BOOT/mnt/gaokun3-pkgs" 2>/dev/null || true
      umount "$ARCH_BOOT/mnt/target" 2>/dev/null || true
      umount "$ARCH_BOOT/var/cache/pacman/pkg" 2>/dev/null || true
      umount "$ARCH_BOOT/dev/pts" 2>/dev/null || true
      umount "$ARCH_BOOT/dev" 2>/dev/null || true
      umount "$ARCH_BOOT/proc" 2>/dev/null || true
      umount "$ARCH_BOOT/sys" 2>/dev/null || true
      umount "$ARCH_BOOT/run" 2>/dev/null || true
      umount "$ARCH_BOOT" 2>/dev/null || true
    }
    trap cleanup_arch EXIT

    rm -f "$ARCH_BOOT/etc/resolv.conf"
    if [[ -s /run/systemd/resolve/resolv.conf ]]; then
      cp /run/systemd/resolve/resolv.conf "$ARCH_BOOT/etc/resolv.conf"
    else
      cp /etc/resolv.conf "$ARCH_BOOT/etc/resolv.conf"
    fi

    mkdir -p "$ARCH_BOOT/mnt/target" "$ARCH_BOOT/mnt/gaokun3-pkgs" "$ARCH_BOOT/var/cache/pacman/pkg"
    mount --bind "$ARCH_BOOT" "$ARCH_BOOT"
    mount --make-private "$ARCH_BOOT"
    mount --bind /dev "$ARCH_BOOT/dev"
    mount --make-private "$ARCH_BOOT/dev"
    mount --bind /dev/pts "$ARCH_BOOT/dev/pts"
    mount --make-private "$ARCH_BOOT/dev/pts"
    mount -t proc proc "$ARCH_BOOT/proc"
    mount -t sysfs sys "$ARCH_BOOT/sys"
    mount -t tmpfs tmpfs "$ARCH_BOOT/run"
    mount --bind "$PACMAN_CACHE" "$ARCH_BOOT/var/cache/pacman/pkg"
    mount --make-private "$ARCH_BOOT/var/cache/pacman/pkg"
    mount --bind "$ROOTFS_DIR" "$ARCH_BOOT/mnt/target"
    mount --make-private "$ARCH_BOOT/mnt/target"
    mount --bind "$GAOKUN_PKGS_DIR" "$ARCH_BOOT/mnt/gaokun3-pkgs"
    mount --make-private "$ARCH_BOOT/mnt/gaokun3-pkgs"

    echo "==> Installing Arch Linux ARM packages via pacstrap (${#PACKAGES[@]} entries)"
    chroot "$ARCH_BOOT" /usr/bin/env LC_ALL=C bash -euo pipefail -c '
      if [[ ! -f /etc/pacman.d/gnupg/trustdb.gpg ]]; then
        pacman-key --init
        pacman-key --populate archlinuxarm
      fi
      pacman -Sy --noconfirm --needed arch-install-scripts
      pacstrap -K -c /mnt/target "$@"
      mkdir -p /mnt/target/var/tmp/gaokun3-pkgs
      cp /mnt/gaokun3-pkgs/*.pkg.tar.zst /mnt/target/var/tmp/gaokun3-pkgs/
      arch-chroot /mnt/target bash -euo pipefail -c "pacman -U --noconfirm /var/tmp/gaokun3-pkgs/*.pkg.tar.zst"
      rm -rf /mnt/target/var/tmp/gaokun3-pkgs
      if [[ -f /mnt/target/etc/locale.gen ]]; then
        sed -i -E \
          -e "s/^# *(en_US\.UTF-8 UTF-8)/\1/" \
          -e "s/^# *(zh_CN\.UTF-8 UTF-8)/\1/" \
          /mnt/target/etc/locale.gen
        arch-chroot /mnt/target locale-gen
      fi
    ' -- "${PACKAGES[@]}"

    cleanup_arch
    trap - EXIT

    rm -f "$ROOTFS_DIR/etc/resolv.conf"
    if [[ -f "$ROOTFS_DIR/usr/lib/systemd/system/systemd-resolved.service" ]]; then
      ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
    fi
    record_sensor_config
    echo "Rootfs build complete: $ROOTFS_DIR"
    exit 0
    ;;
esac

cleanup() {
  set +e
  rm -f "$ROOTFS_DIR/usr/sbin/policy-rc.d"
  umount "$ROOTFS_DIR/dev/pts" 2>/dev/null || true
  umount "$ROOTFS_DIR/dev" 2>/dev/null || true
  umount "$ROOTFS_DIR/proc" 2>/dev/null || true
  umount "$ROOTFS_DIR/sys" 2>/dev/null || true
  umount "$ROOTFS_DIR/run" 2>/dev/null || true
}
trap cleanup EXIT

# Prevent packages from starting daemons inside the chroot.
cat > "$ROOTFS_DIR/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 0755 "$ROOTFS_DIR/usr/sbin/policy-rc.d"

# Provide host DNS resolution for apt during chroot installation.
rm -f "$ROOTFS_DIR/etc/resolv.conf"
if [[ -s /run/systemd/resolve/resolv.conf ]]; then
  cp /run/systemd/resolve/resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
else
  cp /etc/resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
fi

mount --bind /dev "$ROOTFS_DIR/dev"
mount --make-private "$ROOTFS_DIR/dev"
mount --bind /dev/pts "$ROOTFS_DIR/dev/pts"
mount --make-private "$ROOTFS_DIR/dev/pts"
mount -t proc proc "$ROOTFS_DIR/proc"
mount -t sysfs sys "$ROOTFS_DIR/sys"
mount -t tmpfs tmpfs "$ROOTFS_DIR/run"

echo "==> Installing packages from $PKG_LIST (${#PACKAGES[@]} entries)"
chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive \
  apt-get update
chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive \
  apt-get install -y "${PACKAGES[@]}"

echo "==> Installing Gaokun3 userspace packages (${PACKAGES_RELEASE})"
mkdir -p "$ROOTFS_DIR/tmp/gaokun3-pkgs"
cp "$GAOKUN_PKGS_DIR"/*.deb "$ROOTFS_DIR/tmp/gaokun3-pkgs/"
chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive \
  bash -euo pipefail -c '
    apt-get install -y --allow-downgrades /tmp/gaokun3-pkgs/*.deb
    for deb in /tmp/gaokun3-pkgs/*.deb; do
      pkg="$(dpkg-deb -f "$deb" Package)"
      if [[ "$pkg" != "gaokun3-sensors-config" ]]; then apt-mark hold "$pkg"; fi
    done
  '
rm -rf "$ROOTFS_DIR/tmp/gaokun3-pkgs"

if [[ ( "$DISTRO" == "debian" || "$DISTRO" == "ubuntu" ) && -f "$ROOTFS_DIR/etc/locale.gen" ]]; then
  sed -i -E \
    -e 's/^# *(en_US\.UTF-8 UTF-8)/\1/' \
    -e 's/^# *(zh_CN\.UTF-8 UTF-8)/\1/' \
    "$ROOTFS_DIR/etc/locale.gen"
  chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C locale-gen
  # Seed a non-empty default locale so Ubuntu accountsservice SetLanguage()
  # finds a valid FormatsLocale fallback during gnome-initial-setup.
  printf 'LANG=en_US.UTF-8\n' > "$ROOTFS_DIR/etc/default/locale"
  printf 'LANG=en_US.UTF-8\n' > "$ROOTFS_DIR/etc/locale.conf"
fi

chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive \
  apt-get clean

# Remove temporary build-host DNS file and point to systemd-resolved stub if present.
rm -f "$ROOTFS_DIR/etc/resolv.conf"
if [[ -f "$ROOTFS_DIR/usr/lib/systemd/system/systemd-resolved.service" ]]; then
  ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
fi

cleanup
trap - EXIT

record_sensor_config
echo "Rootfs build complete: $ROOTFS_DIR"
