#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build.env
. "$REPO_DIR/build.env"

DISTRO="${1:-}"
DESKTOP="${2:-}"

if [[ ( "$DISTRO" != "ubuntu" && "$DISTRO" != "debian" && "$DISTRO" != "fedora" && "$DISTRO" != "arch" ) || ( "$DESKTOP" != "gnome" && "$DESKTOP" != "kde" && "$DESKTOP" != "minimal" ) ]]; then
  echo "Supported targets: ubuntu|debian|fedora|arch with gnome|kde|minimal (got: '$DISTRO' '$DESKTOP')." >&2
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

UPDATE_KEY="$REPO_DIR/board/repo/gaokun3.asc"
printf '%s  %s\n' "$UPDATE_REPO_KEY_SHA256" "$UPDATE_KEY" | sha256sum -c -
PACKAGES=()
declare -A seen=()
if [[ "$DESKTOP" == "minimal" ]]; then
  PACKAGE_LISTS=("$REPO_DIR/packages/$DISTRO/minimal.txt")
else
  PACKAGE_LISTS=("$REPO_DIR/packages/$DISTRO/common.txt" "$REPO_DIR/packages/$DISTRO/$DESKTOP.txt")
fi
for list in "${PACKAGE_LISTS[@]}"; do
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "$line" ]] || continue
    [[ "$line" != -* && "$line" != *[[:space:]]* ]] || { echo "Invalid entry in $list: $line" >&2; exit 1; }
    if [[ -z "${seen[$line]:-}" ]]; then
      PACKAGES+=("$line")
      seen[$line]=1
    fi
  done < "$list"
done
[[ ${#PACKAGES[@]} -gt 0 ]]
echo "==> $DISTRO/$DESKTOP: ${PACKAGES[*]}"

WORKDIR="${WORKDIR:-$REPO_DIR/out}"
mkdir -p "$WORKDIR/cache" "$WORKDIR/rootfs"
WORKDIR="$(cd -- "$WORKDIR" && pwd)"

ROOTFS_DIR="$WORKDIR/rootfs/${DISTRO}-${DESKTOP}"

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
    install -Dm0644 "$UPDATE_KEY" "$ROOTFS_DIR/etc/pki/rpm-gpg/RPM-GPG-KEY-gaokun3"
    mkdir -p "$ROOTFS_DIR/etc/yum.repos.d"
    cat > "$ROOTFS_DIR/etc/yum.repos.d/gaokun3.repo" <<EOF
[gaokun3]
name=Gaokun3
baseurl=$UPDATE_REPO_URL/rpm/
enabled=1
priority=5
skip_if_unavailable=False
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-gaokun3
EOF
    echo "==> Installing Fedora ${FEDORA_VERSION} packages via $CONTAINER_RUNTIME ($FEDORA_CONTAINER, ${#PACKAGES[@]} entries)"
    FEDORA_WEAK_DEPS=True
    if [[ "$DESKTOP" == "minimal" ]]; then
      FEDORA_WEAK_DEPS=False
    fi
    "$CONTAINER_RUNTIME" run --rm --privileged \
      -v "$ROOTFS_DIR:/target" \
      -v "$DNF_CACHE:/dnf-cache" \
      -v "$ROOTFS_DIR/etc/yum.repos.d/gaokun3.repo:/etc/yum.repos.d/gaokun3.repo:ro" \
      -v "$UPDATE_KEY:/etc/pki/rpm-gpg/RPM-GPG-KEY-gaokun3:ro" \
      -e GAOKUN3_UKI_DEFER=1 \
      -e FEDORA_WEAK_DEPS="$FEDORA_WEAK_DEPS" \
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
          --setopt=install_weak_deps="${FEDORA_WEAK_DEPS}" \
          --exclude=kernel,kernel-core,kernel-modules,kernel-modules-core \
          -y install "${@:2}"
      ' -- "$FEDORA_VERSION" "${PACKAGES[@]}"

    rm -f "$ROOTFS_DIR/etc/resolv.conf"
    if [[ -f "$ROOTFS_DIR/usr/lib/systemd/system/systemd-resolved.service" ]]; then
      ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOTFS_DIR/etc/resolv.conf"
    fi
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

    mkdir -p "$ARCH_BOOT/mnt/target" "$ARCH_BOOT/var/cache/pacman/pkg"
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
    install -m0644 "$UPDATE_KEY" "$ARCH_BOOT/gaokun3.asc"
    install -m0755 "$REPO_DIR/board/repo/gaokun3-pacman-init" "$ARCH_BOOT/init-keyring"
    cat > "$ARCH_BOOT/project.conf" <<EOF
[gaokun3]
SigLevel = Required TrustedOnly
Server = $UPDATE_REPO_URL/arch/

EOF
    echo "==> Installing Arch Linux ARM packages via pacstrap (${#PACKAGES[@]} entries)"
    chroot "$ARCH_BOOT" /usr/bin/env LC_ALL=C FINGERPRINT="$UPDATE_REPO_FINGERPRINT" bash -euo pipefail -c '
      if [[ ! -f /etc/pacman.d/gnupg/trustdb.gpg ]]; then
        pacman-key --init
        pacman-key --populate archlinuxarm
      fi
      pacman -Sy --noconfirm --needed arch-install-scripts
      pacstrap -K -c /mnt/target base archlinuxarm-keyring
      install -Dm644 /gaokun3.asc /mnt/target/usr/share/gaokun3/gaokun3.asc
      install -Dm755 /init-keyring /mnt/target/usr/lib/gaokun3/pacman-init
      # Keep the signed overlay before distro repositories for same-name packages.
      conf=/mnt/target/etc/pacman.conf
      grep -qx "\[core\]" "$conf"
      sed -i "/^\[core\]$/e cat /project.conf" "$conf"
      arch-chroot /mnt/target /usr/lib/gaokun3/pacman-init "$FINGERPRINT"
      arch-chroot /mnt/target env GAOKUN3_UKI_DEFER=1 pacman -Syu --needed --noconfirm "$@"
      arch-chroot /mnt/target gpgconf --homedir /etc/pacman.d/gnupg --kill all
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

apt=(chroot "$ROOTFS_DIR" /usr/bin/env LC_ALL=C DEBIAN_FRONTEND=noninteractive GAOKUN3_UKI_DEFER=1 apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any)
if [[ ! -s "$ROOTFS_DIR/etc/ssl/certs/ca-certificates.crt" ]]; then
  "${apt[@]}" update
  "${apt[@]}" install -y --no-install-recommends ca-certificates
fi
install -Dm0644 "$UPDATE_KEY" "$ROOTFS_DIR/usr/share/keyrings/gaokun3.asc"
suite=apt-ubuntu-26.04
[[ "$DISTRO" != debian ]] || suite="apt-debian-$DEBIAN_SUITE"
mkdir -p "$ROOTFS_DIR/etc/apt/"{sources.list.d,preferences.d}
for index in apt "$suite"; do
  printf 'deb [arch=arm64 signed-by=/usr/share/keyrings/gaokun3.asc] %s/%s/ ./\n' "$UPDATE_REPO_URL" "$index"
done > "$ROOTFS_DIR/etc/apt/sources.list.d/gaokun3.list"
cat > "$ROOTFS_DIR/etc/apt/preferences.d/gaokun3" <<EOF
Package: hexagonrpcd libssc2 libfprint-2-2 libspa-0.2-libcamera iio-sensor-proxy libcamera-gaokun qcom-va-driver
Pin: release o=Gaokun3
Pin-Priority: 990
EOF
"${apt[@]}" update
if [[ "$DESKTOP" == "minimal" ]]; then
  "${apt[@]}" install -y --no-install-recommends "${PACKAGES[@]}"
else
  "${apt[@]}" install -y "${PACKAGES[@]}"
fi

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

echo "Rootfs build complete: $ROOTFS_DIR"
