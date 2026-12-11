# gaokun3/build

ARM64 Linux desktop image build scripts and board adaptations for Huawei MateBook E Go (Gaokun3 / SC8280XP).

Supported targets: **Ubuntu 26.04.1**, **Debian 14 (`forky`)**, **Fedora 45**, and **Arch Linux ARM**, each with **GNOME** or **KDE Plasma** (GPT + `systemd-boot` + UKI + `dracut`).

## Requirements

An ARM64 Linux host (or VM) is required for `rootfs` and `image` builds. Kernel compilation works natively on ARM64 Linux or with an `aarch64-linux-gnu-` cross-compiler.

Ubuntu/Debian host packages (add `docker.io` or `podman` when building Fedora):

```bash
sudo apt-get update
sudo apt-get install -y \
  bc bison flex gcc make libssl-dev libelf-dev dwarves ccache \
  curl git rsync parted dosfstools e2fsprogs zstd systemd-ukify \
  debootstrap debian-archive-keyring podman
```

## Package-based image assembly (validation branch)

Build platform packages independently in `gaokun3/packages:platform-packaging`. Download the matching DEB (Ubuntu/Debian), RPM (Fedora), or Arch artifact and its manifest. Set `PLATFORM_PACKAGES_DIR` to that extracted directory when running `sudo ./build.sh image ...`; the image script validates kernel/firmware commits and checksums and installs only runtime packages via the target package manager. No headers are installed. Initial UKI generation invokes the same installed kernel-install plugin used by package upgrades. `GAOKUN3_LEGACY_BUILD=1` explicitly enables the old staged-kernel/firmware path for rollback. No package release is required for this validation branch.

## Build Steps

```bash
./build.sh kernel
sudo ./build.sh rootfs ubuntu gnome   # distro: ubuntu|debian|fedora|arch, desktop: gnome|kde
sudo ./build.sh image ubuntu gnome
```

Stages:

- `kernel` (`scripts/01-kernel.sh`): Fetches the pinned commit from `gaokun3/linux` (`dev` branch), builds `Image`, modules, and DTB with `gaokun3_defconfig`, and records the actual `kernelrelease`.
- `rootfs` (`scripts/02-rootfs.sh`): Builds the target rootfs from `packages/<distro>/<desktop>.txt` and installs the pinned sensor/fingerprint/camera/VA-API packages from `gaokun3/packages`:
  - `ubuntu`: Official Ubuntu Base 26.04.1 ARM64 tarball + chroot `apt-get` (default recommends).
  - `debian`: `debootstrap --variant=minbase` for Debian 14 (`forky`) + chroot `apt-get` (default recommends).
  - `fedora`: Official `fedora:45` container (`docker` or `podman`) running `dnf5 --installroot` with mandatory group packages and weak dependencies enabled.
  - `arch`: Cached official Arch Linux ARM bootstrapper running `pacstrap -K`.
- `image` (`scripts/03-image.sh`): Verifies local firmware and the sensor companion, creates a GPT disk image (`1 GiB` FAT32 ESP + `11 GiB` ext4 root), applies `board/` adaptations, generates the initramfs with `dracut`, builds a UKI (`EFI/Linux/<distro>-<kernelrelease>.efi`) for `systemd-boot`, applies offline SELinux labeling on Fedora, and compresses the image.

`image` only touches newly created image files; it never modifies host disks or EFI NVRAM. Local runs and `.github/workflows/build-image.yml` execute the same `./build.sh` commands.

The SSC profile is provided by the versioned **gaokun3-sensors-config** package,
pinned separately from the userspace bundle. The image supplies the existing
RSCS.bin companion and chooses which services to enable. Rebuild rootfs before
assembling an image after changing this pin.

## Configuration

- `build.env`: Pins kernel repo/commit/DTB/cmdline, `gaokun3/packages` release tag/SHA-256, upstream distro sources, and partition sizes.
- `packages/<distro>/<desktop>.txt`: Editable package lists for each distro and desktop combination.
- `firmware/`: Local firmware files and `SHA256SUMS` (see [`firmware/README.md`](firmware/README.md)).
- `board/`: Feature-organized board configuration (`audio/`, `bluetooth/`, `camera/`, `dracut/`, `fingerprint/`, `firstboot/`, `modules/`, `sddm/`, `sensors/`).
- Optional environment variables:
  - `WORKDIR`: Output and cache directory (default: `./out`).
  - `JOBS`: Parallel build jobs for `kernel` (default: `nproc`).
  - `KERN_SRC`: Override kernel checkout path.
  - `CONTAINER_RUNTIME`: Override container CLI for Fedora rootfs (`docker` or `podman`, auto-detected by default).

Images keep upstream repositories, themes, and desktop defaults. No default user password or passwordless `sudo` is configured; GNOME uses GNOME Initial Setup, Fedora KDE uses Plasma Setup, and Ubuntu/Debian/Arch KDE run a `tty1` first-boot user prompt before the display manager, while `/etc/machine-id` is generated on first boot.

## Desktop kernel migration

See [DESKTOP-MIGRATION.md](DESKTOP-MIGRATION.md) for the pinned baseline, downstream compatibility changes, rollback instructions and hardware regression checks. The existing package release remains pinned until the new packages are built and verified.

## Outputs

Artifacts are written to `out/artifacts/` (or `$WORKDIR/artifacts/`):

- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.img` (raw GPT disk image)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.img.zst` (zstd-compressed image)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.sha256` (SHA-256 checksums for raw and compressed images)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.manifest.txt` (build metadata)

A successful build only verifies image assembly; hardware functionality must be verified on device.
