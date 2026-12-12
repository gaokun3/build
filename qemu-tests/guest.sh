#!/usr/bin/env bash
set -euo pipefail
# The verified original has already booted with a temporary disk overlay.
# Adapt only this runner's disposable copy for a separate userspace test.
pkg=$(apt-cache depends linux-image-generic | awk '$1=="Depends:" && $2 ~ /^linux-image-[0-9]/ {print $2; exit}')
[[ "$pkg" == linux-image-[0-9]*-generic ]]
rel="${pkg#linux-image-}"
echo "$rel" | tee evidence/generic-kernel.txt
mkdir -p generic root
cd generic
apt-get download "$pkg" "linux-modules-$rel" "linux-modules-extra-$rel"
for pkgfile in *.deb; do dpkg-deb -x "$pkgfile" .; done
rm ./*.deb
cd ..
image="generic/boot/vmlinuz-$rel"
file "$image"
case "$(file -b "$image")" in
    *gzip*) gzip -dc "$image" > Image ;;
    *Zstandard*) zstd -dc "$image" > Image ;;
    *) cp "$image" Image ;;
esac
file Image
if [[ -d "generic/usr/lib/modules/$rel" ]]; then
    mods="generic/usr/lib/modules/$rel"
else
    mods="generic/lib/modules/$rel"
fi
test -d "$mods/kernel"
if [[ ! -d "/lib/modules/$rel" ]]; then
    sudo cp -a "$mods" /lib/modules/
    sudo depmod "$rel"
fi
if [[ ! -e "/boot/config-$rel" ]]; then sudo install -m644 "generic/boot/config-$rel" /boot/; fi
cp -a /etc/initramfs-tools init-config
mkdir -p init-config/conf.d
printf 'MODULES=list\nCOMPRESS=gzip\nRESUME=none\n' > init-config/conf.d/zz-qemu
printf '%s\n' virtio_pci virtio_blk virtio_net virtio_rng virtio_gpu ext4 vfat nls_cp437 nls_iso8859-1 > init-config/modules
sudo mkinitramfs -d "$PWD/init-config" -o "$PWD/initrd" "$rel"
sudo chmod 644 initrd
ls -lh initrd
loop=$(sudo losetup --show -fP disk.img)
cleanup() {
    if mountpoint -q root; then sudo umount root; fi
    sudo losetup -d "$loop"
}
trap cleanup EXIT
sudo udevadm settle
sudo mount "${loop}p2" root
sudo grep -E 'VIRTIO_MENU|SERIAL_AMBA_PL011|PCI_HOST_GENERIC|BLK_DEV_NVME|CONFIG_ACPI=|CONFIG_EFI=' root/usr/lib/modules/*/config | tee evidence/board-config.txt
sudo cp -a "$mods" root/usr/lib/modules/
sudo depmod -b "$PWD/root" "$rel"
sudo install -Dm755 qemu-tests/probe.sh root/usr/local/libexec/qemu-probe
sudo install -Dm644 qemu-tests/probe.service root/etc/systemd/system/qemu-probe.service
if [[ -e root/etc/selinux/targeted/contexts/files/file_contexts ]]; then
    sudo chroot root setfiles -F /etc/selinux/targeted/contexts/files/file_contexts /usr/local/libexec /etc/systemd/system/qemu-probe.service "/usr/lib/modules/$rel"
fi
sudo df -h root
