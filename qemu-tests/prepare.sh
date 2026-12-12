#!/usr/bin/env bash
set -euo pipefail
mkdir evidence
sudo apt-get -qq update
sudo apt-get install -y --no-install-recommends qemu-system-arm qemu-efi-aarch64 qemu-utils qemu-system-data \
    zstd initramfs-tools-core busybox-initramfs kmod python3-pil file tesseract-ocr tesseract-ocr-eng
qemu-system-aarch64 --version
cd input
zstd -d --sparse ./*.img.zst
sha256sum -c ./*.sha256
grep -Fx "distro=$DISTRO" ./*.manifest.txt
grep -Fx "desktop=$DESKTOP" ./*.manifest.txt
grep -Fx "packages_sha256=$(sha256sum ./*.packages.txt | cut -d' ' -f1)" ./*.manifest.txt
cat ./*.manifest.txt
for name in gaokun3-userspace gaokun3-sensors-config gaokun3-support libcamera-gaokun qcom-va-driver; do
    grep -E "^$name " ./*.packages.txt
done
cp ./*.manifest.txt ./*.sha256 ./*.packages.txt ../evidence/
mv ./*.img ../disk.img
rm ./*.img.zst
cd ..
df -h .
if [[ -r /usr/share/AAVMF/AAVMF_CODE.fd ]]; then
    cp /usr/share/AAVMF/AAVMF_VARS.fd vars.fd
else
    test -s /usr/share/qemu-efi-aarch64/QEMU_EFI.fd
fi
