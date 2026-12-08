# gaokun3/build

ARM64 Linux desktop image build scripts and board adaptations for Huawei MateBook E Go (Gaokun3 / SC8280XP).

Currently implemented: **Ubuntu 26.04.1 GNOME / KDE** (GPT + `systemd-boot` + UKI + `dracut`).

## Requirements

An ARM64 Linux host (or VM) is required for `rootfs` and `image` builds. Kernel compilation works natively on ARM64 Linux or with an `aarch64-linux-gnu-` cross-compiler.

Ubuntu/Debian host packages:

```bash
sudo apt-get update
sudo apt-get install -y \
  bc bison flex gcc make libssl-dev libelf-dev dwarves ccache \
  curl git rsync parted dosfstools e2fsprogs zstd systemd-ukify
```

## Build Steps

```bash
./build.sh kernel
sudo ./build.sh rootfs ubuntu gnome   # or: kde
sudo ./build.sh image ubuntu gnome    # or: kde
```

Stages:

- `kernel`: Fetches the pinned commit from `gaokun3-dev/linux`, builds `Image`, modules, and DTB with `gaokun3_defconfig`, and records the actual `kernelrelease`.
- `rootfs`: Downloads and verifies official Ubuntu Base 26.04.1 ARM64, then installs packages from `packages/ubuntu/<desktop>.txt` inside chroot with default APT recommends.
- `image`: Verifies local kernel firmware in `firmware/` against `firmware/SHA256SUMS`, creates a GPT disk image (`1 GiB` FAT32 ESP + `11 GiB` ext4 root), applies `board/` adaptations, generates the initramfs with `dracut`, builds a UKI (`EFI/Linux/ubuntu-<kernelrelease>.efi`) for `systemd-boot`, and compresses the image.

`image` only touches newly created image files; it never modifies host disks or EFI NVRAM. Local runs and `.github/workflows/build-ubuntu-gnome.yml` execute the same `./build.sh` commands.

## Configuration

- `build.env`: Pins kernel repo/commit/DTB/cmdline, Ubuntu Base URL/SHA-256, and partition sizes.
- `packages/ubuntu/{gnome,kde}.txt`: Editable package lists for Ubuntu GNOME and KDE rootfs.
- `firmware/`: Local firmware files and `SHA256SUMS` (see [`firmware/README.md`](firmware/README.md)).
- `board/`: Feature-organized board configuration (`audio/`, `bluetooth/`, `dracut/`, `fingerprint/`, `firstboot/`, `modules/`, `sensors/`).
- Optional environment variables:
  - `WORKDIR`: Output and cache directory (default: `./out`).
  - `JOBS`: Parallel build jobs for `kernel` (default: `nproc`).
  - `KERN_SRC`: Override kernel checkout path.

The image keeps Ubuntu's default repositories, theme, and desktop settings. No default user password or passwordless `sudo` is configured; GNOME uses GNOME Initial Setup and KDE runs a `tty1` first-boot user prompt before SDDM to create the initial user, while `/etc/machine-id` is generated on first boot.

## Outputs

Artifacts are written to `out/artifacts/` (or `$WORKDIR/artifacts/`):

- `ubuntu-<version>-<desktop>-gaokun3-<kernelrelease>.img` (raw GPT disk image)
- `ubuntu-<version>-<desktop>-gaokun3-<kernelrelease>.img.zst` (zstd-compressed image)
- `ubuntu-<version>-<desktop>-gaokun3-<kernelrelease>.sha256` (SHA-256 checksums for raw and compressed images)
- `ubuntu-<version>-<desktop>-gaokun3-<kernelrelease>.manifest.txt` (build metadata)

A successful build only verifies image assembly; hardware functionality must be verified on device.
