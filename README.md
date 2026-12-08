# gaokun3/build

ARM64 Linux desktop image build scripts and board adaptations for Huawei MateBook E Go (Gaokun3 / SC8280XP).

Currently implemented: **Ubuntu 26.04.1** and **Debian 14 (`forky`)** with **GNOME** or **KDE** (GPT + `systemd-boot` + UKI + `dracut`).

## Requirements

An ARM64 Linux host (or VM) is required for `rootfs` and `image` builds. Kernel compilation works natively on ARM64 Linux or with an `aarch64-linux-gnu-` cross-compiler.

Ubuntu/Debian host packages:

```bash
sudo apt-get update
sudo apt-get install -y \
  bc bison flex gcc make libssl-dev libelf-dev dwarves ccache \
  curl git rsync parted dosfstools e2fsprogs zstd systemd-ukify \
  debootstrap debian-archive-keyring
```

## Build Steps

```bash
./build.sh kernel
sudo ./build.sh rootfs ubuntu gnome   # distro: ubuntu|debian, desktop: gnome|kde
sudo ./build.sh image ubuntu gnome
```

Stages:

- `kernel`: Fetches the pinned commit from `gaokun3-dev/linux`, builds `Image`, modules, and DTB with `gaokun3_defconfig`, and records the actual `kernelrelease`.
- `rootfs`: Bootstraps official Ubuntu Base 26.04.1 ARM64 or Debian 14 (`forky`) `minbase` via `debootstrap`, then installs packages from `packages/<distro>/<desktop>.txt` inside chroot with default APT recommends.
- `image`: Verifies local firmware and sensor configs, creates a GPT disk image (`1 GiB` FAT32 ESP + `11 GiB` ext4 root), applies `board/` adaptations, generates the initramfs with `dracut`, builds a UKI (`EFI/Linux/<distro>-<kernelrelease>.efi`) for `systemd-boot`, and compresses the image.

`image` only touches newly created image files; it never modifies host disks or EFI NVRAM. Local runs and `.github/workflows/build-image.yml` execute the same `./build.sh` commands.

## Configuration

- `build.env`: Pins kernel repo/commit/DTB/cmdline, Ubuntu Base URL/SHA-256, Debian suite/mirror, and partition sizes.
- `packages/<distro>/<desktop>.txt`: Editable package lists for each distro and desktop combination.
- `firmware/`: Local firmware files and `SHA256SUMS` (see [`firmware/README.md`](firmware/README.md)).
- `board/`: Feature-organized board configuration (`audio/`, `bluetooth/`, `dracut/`, `fingerprint/`, `firstboot/`, `modules/`, `sddm/`, `sensors/`).
- Optional environment variables:
  - `WORKDIR`: Output and cache directory (default: `./out`).
  - `JOBS`: Parallel build jobs for `kernel` (default: `nproc`).
  - `KERN_SRC`: Override kernel checkout path.

Images keep upstream repositories, themes, and desktop defaults. No default user password or passwordless `sudo` is configured; GNOME uses GNOME Initial Setup and KDE runs a `tty1` first-boot user prompt before SDDM to create the initial user, while `/etc/machine-id` is generated on first boot.

## Outputs

Artifacts are written to `out/artifacts/` (or `$WORKDIR/artifacts/`):

- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.img` (raw GPT disk image)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.img.zst` (zstd-compressed image)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.sha256` (SHA-256 checksums for raw and compressed images)
- `<distro>-<version>-<desktop>-gaokun3-<kernelrelease>.manifest.txt` (build metadata)

A successful build only verifies image assembly; hardware functionality must be verified on device.
