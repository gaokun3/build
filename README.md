# gaokun3/build

ARM64 Linux desktop image builder for Huawei MateBook E Go (Gaokun3 / SC8280XP). Ubuntu 26.04.1, Debian 14 (forky), Fedora 45, and Arch Linux ARM are supported with GNOME or KDE Plasma. Images use GPT, systemd-boot, UKI and dracut.

## Requirements

Use an ARM64 Linux host or VM. Install the normal host tools:

```bash
sudo apt-get update
sudo apt-get install -y curl git rsync parted dosfstools e2fsprogs zstd \
  debootstrap debian-archive-keyring python3
```

Fedora rootfs additionally needs Docker or Podman.

## Build

```bash
sudo ./build.sh rootfs ubuntu gnome
sudo ./build.sh image ubuntu gnome
```

Choose ubuntu, debian, fedora or arch and gnome or kde. The image stage automatically downloads only the runtime packages from the three pinned public releases in build.env. Each component manifest is SHA256-pinned and binds its package assets; no GitHub login, Actions token or run ID is required. Optionally prefetch with ./build.sh platform ubuntu. For local validation only, set PLATFORM_PACKAGES_DIR to the trusted extracted artifact directory when assembling the image.

- platform: acquire the independent native kernel, firmware and support packages. Never build the kernel here.
- rootfs: install distro packages and the pinned Gaokun3 userspace and sensor configuration packages.
- image: create a new GPT image, install the native platform runtime packages (no headers), set device-specific cmdline/fstab, apply image-only board settings and call the installed UKI hook. No host disk or EFI NVRAM changes.

GitHub Actions uses the same CLI. Select a distro (or all four) and desktop. Changes to build.env or the image workflow on main trigger GNOME artifact builds for all four distributions. Each image is checksum-verified and its compressed stream is tested before upload; the manifest and checksums are printed in the job log. Image release publication remains explicit and manual.

## Configuration

- build.env: exact kernel/firmware source pins, independent platform release tags and manifest SHA256 values, userspace release checksums, upstream distro sources and partition sizes.
- packages/<distro>/<desktop>.txt: editable package lists.
- board/: image-specific first-boot, SDDM and Fedora SELinux settings.
- WORKDIR: build output directory (default ./out).
- PLATFORM_PACKAGES_DIR: override the verified platform artifact directory.
- CONTAINER_RUNTIME: Docker or Podman override for Fedora rootfs.

No default user password, passwordless sudo, or desktop preference overrides are added. The previous staged-kernel builder remains accessible in Git history; this branch has only the native package path.

## Outputs and updates

Images, manifests and SHA256 files are in out/artifacts/. The runtime packages own their kernel, modules, DTB, firmware and board configuration. Install later matching native kernel packages with apt, dnf or pacman; do not install headers unless needed. Mount /boot/efi, keep the local cmdline and entry-token, and retain a known-good previous kernel and its modules. The package hook creates UKIs and does not change the existing systemd-boot selection policy. Firmware and support can be updated independently. Older images made with unmanaged copied files require migration testing; do not blindly overwrite distro-owned files.

Platform releases contain individual native packages and SHA256SUMS. For a kernel-only update, download the runtime packages for your distribution from the kernel release and install them together; keep the existing firmware and support packages if dependencies are satisfied. No headers are needed. A successful CI build verifies package contents and image assembly, not physical hardware. Test boot, suspend/resume, audio (including both USB-C ports), Wi-Fi, Bluetooth, cameras, pen, sensors, fingerprint and VA-API on device before publishing.
