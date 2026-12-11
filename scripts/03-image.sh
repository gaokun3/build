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
  echo "Please run as root: sudo ./build.sh image $DISTRO $DESKTOP" >&2
  exit 1
fi

if [[ "$(uname -s)" != "Linux" || "$(uname -m)" != "aarch64" ]]; then
  echo "Image assembly requires an ARM64 Linux host (detected: $(uname -s)/$(uname -m))." >&2
  exit 1
fi

for cmd in parted losetup mkfs.vfat mkfs.ext4 blkid rsync sha256sum zstd chroot mount umount python3; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required tool: $cmd" >&2; exit 1; }
done

WORKDIR="${WORKDIR:-$REPO_DIR/out}"
mkdir -p "$WORKDIR"
WORKDIR="$(cd -- "$WORKDIR" && pwd)"

KERN_STAGE="$WORKDIR/kernel/install"
KREL_FILE="$WORKDIR/kernel/kernelrelease"
ROOTFS_DIR="$WORKDIR/rootfs/${DISTRO}-${DESKTOP}"
FW_DIR="$REPO_DIR/firmware"
ARTIFACTS_DIR="$WORKDIR/artifacts"

LEGACY_BUILD="${GAOKUN3_LEGACY_BUILD:-0}"
case "$DISTRO" in
  ubuntu|debian) PLATFORM_FORMAT=deb ;;
  fedora) PLATFORM_FORMAT=rpm ;;
  arch) PLATFORM_FORMAT=arch ;;
esac
PLATFORM_DIR="${PLATFORM_PACKAGES_DIR:-$WORKDIR/platform-packages/$PLATFORM_FORMAT}"
if [[ "$LEGACY_BUILD" == 1 ]]; then
  command -v ukify >/dev/null
  if [[ ! -f "$KREL_FILE" || ! -d "$KERN_STAGE" ]]; then
    echo "Legacy kernel build not found. Run './build.sh kernel' first." >&2
    exit 1
  fi
  KREL="$(<"$KREL_FILE")"
  FIRMWARE_SOURCE=local
else
  KREL="$(python3 "$REPO_DIR/scripts/platform-packages.py" check "$PLATFORM_DIR" "$DISTRO" "$KERNEL_COMMIT" "$PLATFORM_FIRMWARE_COMMIT")"
  FIRMWARE_SOURCE="$PLATFORM_FIRMWARE_COMMIT"
fi
if [[ ! -d "$ROOTFS_DIR/etc" ]]; then
  echo "Rootfs not found. Run 'sudo ./build.sh rootfs $DISTRO $DESKTOP' first." >&2
  exit 1
fi

SENSOR_SHA_VAR="SENSORS_CONFIG_SHA256_${DISTRO^^}"
SENSOR_LOCK="$ROOTFS_DIR/usr/share/gaokun3/sensors-config.build-sha256"
if [[ ! -f "$SENSOR_LOCK" || "$(<"$SENSOR_LOCK")" != "${!SENSOR_SHA_VAR}" ]]; then
  echo "Sensor package does not match this build. Run 'sudo ./build.sh rootfs $DISTRO $DESKTOP' first." >&2
  exit 1
fi

mkdir -p "$ARTIFACTS_DIR"

if [[ "$LEGACY_BUILD" == 1 ]]; then
  echo "==> Verifying local firmware and the sensor companion binary"
  (cd "$FW_DIR"; sha256sum -c SHA256SUMS >/dev/null)
  (cd "$REPO_DIR/board/sensors"; sha256sum -c SHA256SUMS >/dev/null)
fi

case "$DISTRO" in
  ubuntu) DISTRO_VERSION="$UBUNTU_VERSION" ;;
  debian) DISTRO_VERSION="$DEBIAN_VERSION" ;;
  fedora) DISTRO_VERSION="$FEDORA_VERSION" ;;
  arch)   DISTRO_VERSION="$ARCH_VERSION" ;;
esac

IMAGE_NAME="${DISTRO}-${DISTRO_VERSION}-${DESKTOP}-gaokun3-${KREL}"
IMAGE_RAW="$ARTIFACTS_DIR/${IMAGE_NAME}.img"
IMAGE_ZST="${IMAGE_RAW}.zst"
MANIFEST_FILE="$ARTIFACTS_DIR/${IMAGE_NAME}.manifest.txt"
SHA256_FILE="$ARTIFACTS_DIR/${IMAGE_NAME}.sha256"

# Partition layout: 1 MiB GPT header + 1 GiB FAT32 ESP + 11 GiB ext4 root + 1 MiB backup GPT.
EFI_END_MIB=$((1 + EFI_PART_SIZE_MIB))
ROOT_END_MIB=$((EFI_END_MIB + ROOT_PART_SIZE_MIB))
IMAGE_SIZE_MIB=$((ROOT_END_MIB + 1))

echo "==> Creating GPT disk image ($IMAGE_RAW, ${IMAGE_SIZE_MIB} MiB)"
rm -f "$IMAGE_RAW" "$IMAGE_ZST"
truncate -s "${IMAGE_SIZE_MIB}M" "$IMAGE_RAW"
parted -s "$IMAGE_RAW" mklabel gpt
parted -s "$IMAGE_RAW" mkpart EFI fat32 1MiB "${EFI_END_MIB}MiB"
parted -s "$IMAGE_RAW" set 1 esp on
parted -s "$IMAGE_RAW" mkpart rootfs ext4 "${EFI_END_MIB}MiB" "${ROOT_END_MIB}MiB"

LOOP=""
MNT="$(mktemp -d "$WORKDIR/mnt.XXXXXX")"
cleanup() {
  set +e
  umount "$MNT/dev/pts" 2>/dev/null || true
  umount "$MNT/dev" 2>/dev/null || true
  umount "$MNT/proc" 2>/dev/null || true
  umount "$MNT/sys" 2>/dev/null || true
  umount "$MNT/run" 2>/dev/null || true
  umount "$MNT/boot/efi" 2>/dev/null || true
  umount "$MNT" 2>/dev/null || true
  [[ -n "$LOOP" ]] && losetup -d "$LOOP" 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

LOOP="$(losetup --show -fP "$IMAGE_RAW")"
partprobe "$LOOP" 2>/dev/null || true
udevadm settle 2>/dev/null || true
for _ in $(seq 1 20); do
  [[ -b "${LOOP}p1" && -b "${LOOP}p2" ]] && break
  sleep 0.2
done
mkfs.vfat -F 32 -n EFI "${LOOP}p1"
mkfs.ext4 -F -L rootfs "${LOOP}p2"

EFI_UUID="$(blkid -s UUID -o value "${LOOP}p1")"
ROOT_UUID="$(blkid -s UUID -o value "${LOOP}p2")"

mount "${LOOP}p2" "$MNT"
mkdir -p "$MNT/boot/efi"
mount "${LOOP}p1" "$MNT/boot/efi"

echo "==> Copying rootfs into image"
rsync -aHAX --numeric-ids \
  --exclude='/proc/*' --exclude='/sys/*' --exclude='/dev/*' --exclude='/run/*' \
  "$ROOTFS_DIR/" "$MNT/"
chown root:root "$MNT"
chmod 0755 "$MNT"

mount --bind /dev "$MNT/dev"
mount --make-private "$MNT/dev"
mount --bind /dev/pts "$MNT/dev/pts"
mount --make-private "$MNT/dev/pts"
mount -t proc proc "$MNT/proc"
mount -t sysfs sys "$MNT/sys"
mount -t tmpfs tmpfs "$MNT/run"

if [[ "$LEGACY_BUILD" == 1 ]]; then
echo "==> Installing kernel ($KREL) and firmware"
rm -rf "$MNT/usr/lib/modules/$KREL"
rsync -rlptD --chown=root:root --chmod=Du=rwx,Dgo=rx,Fa+rX,Fgo-w \
  "$KERN_STAGE/" "$MNT/"

install -d "$MNT/usr/lib/firmware"
rsync -rlptD --chown=root:root --chmod=Du=rwx,Dgo=rx,Fa+rX,Fgo-w \
  --exclude='/README.md' --exclude='/SHA256SUMS' \
  "$FW_DIR/" "$MNT/usr/lib/firmware/"

echo "==> Installing Gaokun3 board configuration"
# Audio (ALSA UCM2 + WirePlumber soft-mixer)
install -d "$MNT/usr/share/alsa/ucm2/Qualcomm/sc8280xp" "$MNT/etc/wireplumber/wireplumber.conf.d"
install -m 0644 \
  "$REPO_DIR/board/audio/sc8280xp.conf" \
  "$REPO_DIR/board/audio/HUAWEI-Gaokun3.conf" \
  "$REPO_DIR/board/audio/HUAWEI-Gaokun3-HiFi.conf" \
  "$MNT/usr/share/alsa/ucm2/Qualcomm/sc8280xp/"
install -m 0644 "$REPO_DIR/board/audio/51-gaokun-audio.conf" \
  "$MNT/etc/wireplumber/wireplumber.conf.d/51-gaokun-audio.conf"

# Bluetooth (per-device BDADDR patcher)
install -Dm0755 "$REPO_DIR/board/bluetooth/patch-nvm-bdaddr.py" \
  "$MNT/usr/local/bin/patch-nvm-bdaddr.py"
install -Dm0644 "$REPO_DIR/board/bluetooth/patch-nvm-bdaddr.service" \
  "$MNT/etc/systemd/system/patch-nvm-bdaddr.service"

# Wi-Fi (stable per-SSID MAC for ath11k_pci across reboots)
install -Dm0644 "$REPO_DIR/board/network/10-gaokun3-wifi-mac.conf" \
  "$MNT/etc/NetworkManager/conf.d/10-gaokun3-wifi-mac.conf"

# Initramfs, kernel modules, and fprintd drop-in
install -Dm0644 "$REPO_DIR/board/dracut/90-gaokun3.conf" \
  "$MNT/etc/dracut.conf.d/90-gaokun3.conf"
install -Dm0644 "$REPO_DIR/board/fingerprint/10-gaokun.conf" \
  "$MNT/etc/systemd/system/fprintd.service.d/10-gaokun.conf"
rsync -rlptD --chown=root:root --chmod=Du=rwx,Dgo=rx,Fa+rX,Fgo-w \
  "$REPO_DIR/board/modules/" "$MNT/etc/"

# Camera (prefer qcom-ife hardware ISP pipeline with simple fallback)
install -Dm0644 "$REPO_DIR/board/camera/configuration.yaml" \
  "$MNT/etc/libcamera/configuration.yaml"

# VA-API (allow GStreamer va plugin to use Iris V4L2 stateful backend)
install -Dm0644 "$REPO_DIR/board/vaapi/90-gaokun3-vaapi.conf" \
  "$MNT/etc/environment.d/90-gaokun3-vaapi.conf"
install -Dm0644 "$REPO_DIR/board/vaapi/gaokun3-vaapi.sh" \
  "$MNT/etc/profile.d/gaokun3-vaapi.sh"

# Firmware companion stays separate from the package-owned sensor config.
install -Dm0644 "$REPO_DIR/board/sensors/hexagonrpcd-root/dsp/sdsp/RSCS.bin" \
  "$MNT/usr/share/gaokun3/hexagonrpcd-root/dsp/sdsp/RSCS.bin"

# Keep board services enabled across first-boot `preset-all` (Fedora resets them).
install -Dm0644 "$REPO_DIR/board/systemd/50-gaokun3.preset" \
  "$MNT/usr/lib/systemd/system-preset/50-gaokun3.preset"

else
  echo "==> Installing native Gaokun3 runtime packages ($KREL; no headers)"
  python3 "$REPO_DIR/scripts/platform-packages.py" install "$PLATFORM_DIR" "$DISTRO" "$KERNEL_COMMIT" "$PLATFORM_FIRMWARE_COMMIT" --root "$MNT"
  # The shared UCM dispatcher is still an image-specific override, not
  # claimed by the support package over the distribution's alsa-ucm-conf.
  install -Dm0644 "$MNT/usr/share/gaokun3/ucm2/sc8280xp.conf" "$MNT/usr/share/alsa/ucm2/Qualcomm/sc8280xp/sc8280xp.conf"
  test -s "$MNT/usr/lib/modules/$KREL/vmlinuz"
  test -d "$MNT/usr/lib/modules/$KREL/kernel"
  test -s "$MNT/usr/lib/modules/$KREL/dtb/$KERNEL_DTB"
fi

# Fedora SELinux: allow fprintd to use the gaokun3 fingerprint device and GPIO reset.
if [[ "$DISTRO" == "fedora" ]]; then
  install -d "$MNT/usr/share/gaokun3/selinux"
  install -m 0644 "$REPO_DIR/board/selinux/gaokun3_fprint.te" \
    "$REPO_DIR/board/selinux/gaokun3_fprint.fc" \
    "$MNT/usr/share/gaokun3/selinux/"
fi

# Ubuntu/Debian KDE: ensure SDDM runs on Wayland (for DRM panel orientation).
if [[ "$DESKTOP" == "kde" && ( "$DISTRO" == "ubuntu" || "$DISTRO" == "debian" ) ]]; then
  if [[ ! -f "$MNT/etc/sddm.conf.d/10-wayland.conf" ]]; then
    install -Dm0644 "$REPO_DIR/board/sddm/10-wayland.conf" \
      "$MNT/etc/sddm.conf.d/10-wayland.conf"
  fi
fi

# KDE targets without plasma-setup (Ubuntu, Debian, Arch): prompt for first user on tty1.
if [[ "$DESKTOP" == "kde" && "$DISTRO" != "fedora" ]]; then
  install -Dm0755 "$REPO_DIR/board/firstboot/gaokun3-firstboot-user" \
    "$MNT/usr/local/sbin/gaokun3-firstboot-user"
  install -Dm0644 "$REPO_DIR/board/firstboot/gaokun3-firstboot-user.service" \
    "$MNT/etc/systemd/system/gaokun3-firstboot-user.service"
fi

# Fedora: exclude distro kernel & Gaokun3-patched packages, disable dracut rescue entry, and seed basic locale/keymap/tz.
if [[ "$DISTRO" == "fedora" ]]; then
  if [[ -f "$MNT/etc/dnf/dnf.conf" ]] && ! grep -q '^excludepkgs=' "$MNT/etc/dnf/dnf.conf"; then
    printf '\nexcludepkgs=kernel,kernel-core,kernel-modules,kernel-modules-core,hexagonrpc,libssc,iio-sensor-proxy,libfprint,libcamera-gaokun,pipewire-plugin-libcamera,qcom-va-driver\n' >> "$MNT/etc/dnf/dnf.conf"
  fi
  install -d "$MNT/etc/kernel/install.d"
  ln -sf /dev/null "$MNT/etc/kernel/install.d/51-dracut-rescue.install"
  printf 'LANG=en_US.UTF-8\n' > "$MNT/etc/locale.conf"
  printf 'KEYMAP=us\n' > "$MNT/etc/vconsole.conf"
  ln -sf ../usr/share/zoneinfo/UTC "$MNT/etc/localtime"
fi

# Arch Linux ARM: enable wheel sudoers (with password), protect Gaokun3-patched packages, and seed basic locale/keymap/tz.
if [[ "$DISTRO" == "arch" ]]; then
  install -d -m 0750 "$MNT/etc/sudoers.d"
  printf '%%wheel ALL=(ALL:ALL) ALL\n' > "$MNT/etc/sudoers.d/10-wheel"
  chmod 0440 "$MNT/etc/sudoers.d/10-wheel"
  if [[ -f "$MNT/etc/pacman.conf" ]] && ! grep -q '^IgnorePkg' "$MNT/etc/pacman.conf"; then
    sed -i 's/^#IgnorePkg[[:space:]]*=.*/IgnorePkg = hexagonrpc libssc libfprint libcamera-gaokun pipewire-libcamera qcom-va-driver/' "$MNT/etc/pacman.conf"
  fi
  printf 'LANG=en_US.UTF-8\n' > "$MNT/etc/locale.conf"
  printf 'KEYMAP=us\n' > "$MNT/etc/vconsole.conf"
  ln -sf ../usr/share/zoneinfo/UTC "$MNT/etc/localtime"
fi

cat > "$MNT/etc/fstab" <<EOF
UUID=${ROOT_UUID}  /          ext4  errors=remount-ro,noatime                       0  1
UUID=${EFI_UUID}   /boot/efi  vfat  defaults,nofail,x-systemd.device-timeout=10s    0  2
EOF

printf '%s\n' "$DISTRO" > "$MNT/etc/hostname"

install -d "$MNT/etc/kernel"
printf '%s\n' "$DISTRO" > "$MNT/etc/kernel/entry-token"
printf '%s\n' "$KERNEL_DTB" > "$MNT/etc/kernel/devicetree"
cat > "$MNT/etc/kernel/install.conf" <<'EOF'
layout=uki
initrd_generator=dracut
uki_generator=ukify
EOF

CMDLINE="root=UUID=${ROOT_UUID} rw ${KERNEL_CMDLINE_EXTRA}"
if [[ "$DISTRO" == "fedora" ]]; then
  CMDLINE="${CMDLINE} lsm=landlock,lockdown,yama,loadpin,safesetid,selinux,integrity,bpf"
fi
printf '%s\n' "$CMDLINE" > "$MNT/etc/kernel/cmdline"

echo "==> Generating initramfs with dracut ($KREL)"


chroot "$MNT" /usr/bin/env LC_ALL=C KREL="$KREL" DISTRO="$DISTRO" DESKTOP="$DESKTOP" LEGACY_BUILD="$LEGACY_BUILD" /bin/bash -euo pipefail <<'CHROOT_EOF'
depmod -a "$KREL"

if [[ "$DISTRO" == "fedora" ]]; then
  rpm --rebuilddb
  (
    cd /usr/share/gaokun3/selinux
    checkmodule -M -m -o /tmp/gaokun3_fprint.mod gaokun3_fprint.te
    semodule_package -o /tmp/gaokun3_fprint.pp -m /tmp/gaokun3_fprint.mod -f gaokun3_fprint.fc
    semodule -i /tmp/gaokun3_fprint.pp
    rm -f /tmp/gaokun3_fprint.mod /tmp/gaokun3_fprint.pp
  )
fi

case "${DISTRO}:${DESKTOP}" in
  ubuntu:gnome|debian:gnome)
    systemctl enable gdm3.service
    ;;
  ubuntu:kde|debian:kde)
    systemctl enable sddm.service gaokun3-firstboot-user.service
    ;;
  fedora:gnome|arch:gnome)
    systemctl enable gdm.service
    ;;
  fedora:kde)
    systemctl enable plasmalogin.service plasma-setup.service
    ;;
  arch:kde)
    systemctl enable plasmalogin.service gaokun3-firstboot-user.service
    ;;
esac

systemctl enable NetworkManager.service patch-nvm-bdaddr.service
for unit in ssh.service sshd.service bluetooth.service firewalld.service tuned.service systemd-resolved.service qrtr-ns.service pd-mapper.service hexagonrpcd.service; do
  if [[ ( -f "/usr/lib/systemd/system/$unit" && ! -L "/usr/lib/systemd/system/$unit" ) || ( -f "/etc/systemd/system/$unit" && ! -L "/etc/systemd/system/$unit" ) ]]; then
    systemctl enable "$unit"
  fi
done
# Desktop images use NetworkManager; mask wait-online / chrony-wait so
# first-boot systemd preset-all cannot re-enable them and stall boot.
for unit in systemd-networkd-wait-online.service chrony-wait.service; do
  if [[ -f "/usr/lib/systemd/system/$unit" || -f "/etc/systemd/system/$unit" ]]; then
    systemctl mask "$unit" || true
  fi
done
# SC8280XP has no discrete TPM2; avoid noisy pcrlock failures on boot.
for unit in systemd-pcrlock-firmware-code.service systemd-pcrlock-firmware-config.service systemd-pcrlock-make-policy.service; do
  if [[ -f "/usr/lib/systemd/system/$unit" ]]; then
    systemctl mask "$unit" || true
  fi
done
systemctl set-default graphical.target

if [[ "$LEGACY_BUILD" == 1 ]]; then
  dracut --force --no-hostonly --kver "$KREL" "/boot/initrd.img-$KREL"
  test -s "/boot/initrd.img-$KREL"
else
  # Same installed hook as subsequent package upgrades; never copy the
  # build host's machine-id or cmdline into the image.
  MACHINE_ID="$(systemd-id128 new)" /usr/sbin/gaokun3-uki sync
  test -s "/boot/efi/EFI/Linux/$DISTRO-$KREL.efi"
fi

# Leave machine-id and random seed generation to first boot on each device.
rm -f /var/lib/systemd/random-seed /var/lib/systemd/credential.secret /var/lib/dbus/machine-id
printf 'uninitialized\n' > /etc/machine-id

if [[ "$DISTRO" == "fedora" && -f /etc/selinux/targeted/contexts/files/file_contexts ]]; then
  if [[ -f /etc/selinux/config ]]; then
    sed -i 's/^SELINUX=.*/SELINUX=enforcing/' /etc/selinux/config
  fi
  setfiles -m -e /dev -e /proc -e /sys -e /run -e /boot/efi -F \
    /etc/selinux/targeted/contexts/files/file_contexts /
fi
CHROOT_EOF

echo "==> Installing systemd-boot and building UKI (${DISTRO}-${KREL}.efi)"
SD_BOOT_EFI="$MNT/usr/lib/systemd/boot/efi/systemd-bootaa64.efi"
SD_STUB_EFI="$MNT/usr/lib/systemd/boot/efi/linuxaa64.efi.stub"
for f in "$SD_BOOT_EFI" "$SD_STUB_EFI"; do
  [[ -s "$f" ]] || { echo "Missing systemd-boot EFI binary in rootfs: $f" >&2; exit 1; }
done

OS_RELEASE_FILE="$MNT/usr/lib/os-release"
[[ -f "$OS_RELEASE_FILE" ]] || OS_RELEASE_FILE="$MNT/etc/os-release"

UKI_FILENAME="${DISTRO}-${KREL}.efi"
UKI_PATH="$MNT/boot/efi/EFI/Linux/$UKI_FILENAME"

install -d \
  "$MNT/boot/efi/EFI/systemd" \
  "$MNT/boot/efi/EFI/BOOT" \
  "$MNT/boot/efi/EFI/Linux" \
  "$MNT/boot/efi/loader"

install -m 0644 "$SD_BOOT_EFI" "$MNT/boot/efi/EFI/systemd/systemd-bootaa64.efi"
install -m 0644 "$SD_BOOT_EFI" "$MNT/boot/efi/EFI/BOOT/BOOTAA64.EFI"

if [[ "$LEGACY_BUILD" == 1 ]]; then
ukify build \
  --linux="$MNT/boot/vmlinuz-$KREL" \
  --initrd="$MNT/boot/initrd.img-$KREL" \
  --devicetree="$MNT/usr/lib/linux-image-$KREL/$KERNEL_DTB" \
  --cmdline="@$MNT/etc/kernel/cmdline" \
  --os-release="@$OS_RELEASE_FILE" \
  --uname="$KREL" \
  --stub="$SD_STUB_EFI" \
  --output="$UKI_PATH"

fi

test -s "$UKI_PATH"

cat > "$MNT/boot/efi/loader/loader.conf" <<'EOF'
default @saved
timeout 5
console-mode keep
editor yes
EOF

sync
cleanup
trap - EXIT

if [[ "${SKIP_COMPRESS:-0}" == "1" ]]; then
  echo "==> Skipping zstd compression (SKIP_COMPRESS=1) and writing checksum"
  (
    cd "$ARTIFACTS_DIR"
    sha256sum "$(basename "$IMAGE_RAW")" > "$SHA256_FILE"
  )
  ZST_SIZE=0
else
  echo "==> Compressing image and writing checksums"
  zstd -T0 -19 -f "$IMAGE_RAW" -o "$IMAGE_ZST"

  (
    cd "$ARTIFACTS_DIR"
    sha256sum "$(basename "$IMAGE_RAW")" "$(basename "$IMAGE_ZST")" > "$SHA256_FILE"
  )
  ZST_SIZE="$(stat -c '%s' "$IMAGE_ZST")"
fi

BUILD_COMMIT="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
RAW_SIZE="$(stat -c '%s' "$IMAGE_RAW")"

cat > "$MANIFEST_FILE" <<EOF
image_name=${IMAGE_NAME}
distro=${DISTRO}
distro_version=${DISTRO_VERSION}
desktop=${DESKTOP}
build_time_utc=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
build_repo_commit=${BUILD_COMMIT}
kernel_repo=${KERNEL_REPO}
kernel_commit=${KERNEL_COMMIT}
kernel_defconfig=${KERNEL_DEFCONFIG}
kernel_release=${KREL}
kernel_dtb=${KERNEL_DTB}
packages_release=${PACKAGES_RELEASE}
sensors_config_release=${SENSORS_CONFIG_RELEASE}
sensors_config_sha256=${!SENSOR_SHA_VAR}
firmware_source=${FIRMWARE_SOURCE}
platform_package_mode=$((1 - LEGACY_BUILD))
bootloader=systemd-boot
boot_format=uki
uki_entry=EFI/Linux/${UKI_FILENAME}
partition_table=gpt
efi_size_mib=${EFI_PART_SIZE_MIB}
efi_uuid=${EFI_UUID}
root_size_mib=${ROOT_PART_SIZE_MIB}
root_uuid=${ROOT_UUID}
raw_image=$(basename "$IMAGE_RAW")
raw_size_bytes=${RAW_SIZE}
compressed_image=$(basename "$IMAGE_ZST")
compressed_size_bytes=${ZST_SIZE}
EOF

if [[ -n "${SUDO_UID:-}" && -n "${SUDO_GID:-}" ]]; then
  if [[ "${SKIP_COMPRESS:-0}" == "1" ]]; then
    chown "$SUDO_UID:$SUDO_GID" "$IMAGE_RAW" "$SHA256_FILE" "$MANIFEST_FILE"
  else
    chown "$SUDO_UID:$SUDO_GID" "$IMAGE_RAW" "$IMAGE_ZST" "$SHA256_FILE" "$MANIFEST_FILE"
  fi
fi

echo "Image build complete:"
echo "  raw:        $IMAGE_RAW"
if [[ "${SKIP_COMPRESS:-0}" != "1" ]]; then
  echo "  compressed: $IMAGE_ZST"
fi
echo "  checksums:  $SHA256_FILE"
echo "  manifest:   $MANIFEST_FILE"
