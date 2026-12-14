# gaokun3/build

**English** · [简体中文](README.zh-CN.md)

ARM64 Linux desktop image builder for Huawei MateBook E Go (Gaokun3 / SC8280XP). Kernel, firmware, board support, sensors and other patched userspace are supplied by [gaokun3/packages](https://github.com/gaokun3/packages); [gaokun3/linux](https://github.com/gaokun3/linux) maintains the kernel source. [gaokun3/firmware](https://github.com/gaokun3/firmware) maintains firmware snapshots. Published manifests retain their original source commits. Ubuntu 26.04.1, Debian 14 (forky), Fedora 45, and Arch Linux ARM are supported with GNOME or KDE Plasma. Images use GPT, systemd-boot, UKI and dracut.

## Requirements

Use an ARM64 Linux host or VM. Install the normal host tools:

```bash
sudo apt-get update
sudo apt-get install -y curl git rsync parted dosfstools e2fsprogs zstd \
  debootstrap debian-archive-keyring python3
```

Fedora rootfs additionally needs Docker or Podman. Arch uses the latest upstream ARM64 bootstrap archive over HTTPS without a separate pinned hash or detached-signature check. This follows the rolling release and trusts the HTTPS mirror; distribution package signature checks remain unchanged.

## Build

```bash
sudo ./build.sh rootfs ubuntu gnome
sudo ./build.sh image ubuntu gnome
```

Choose one distribution (`ubuntu`, `debian`, `fedora` or `arch`) and desktop (`gnome` or `kde`) per invocation. Use the same pair for both stages. `WORKDIR` defaults to `./out`. `CONTAINER_RUNTIME` selects Docker or Podman for Fedora.

1. `rootfs` checks the public key hash, configures the [signed repository](https://github.com/gaokun3/repo#readme) and installs the selected packages through APT, DNF5 or Pacman. It defers UKI creation.
2. `image` copies the root filesystem into a new disk image, configures first boot and the target ESP, sets the device kernel arguments and calls the installed UKI hook. It checks the kernel, sensor data, package inventory and UKI. Host disks and EFI NVRAM stay untouched.

## Choosing packages

The builder merges the following files in order and keeps the first occurrence of each name. Use one native package name per line. Blank lines and `#` comments are allowed.

| File | What belongs here |
| --- | --- |
| `packages/<distro>/common.txt` | Both desktops of this distribution. Group the kernel tracking package and `gaokun3-userspace` under `# Gaokun3 packages`, followed by a blank line and distribution packages such as `fprintd`. |
| `packages/<distro>/<desktop>.txt` | Desktop-specific packages, such as Plasma networking tools |

Each distribution has its own list under [packages](packages). To add an application everywhere, edit all four `common.txt` files. The kernel tracking package (`linux-gaokun3` on Ubuntu, Debian and Arch, `kernel-gaokun3` on Fedora) pulls in the runtime, firmware and board support. Headers are optional. Fedora also requests `pd-mapper` explicitly so the desktop includes the service. The [userspace metapackage](https://github.com/gaokun3/packages/blob/main/userspace.json) pulls in the matching drivers, libraries and `gaokun3-sensors-config`. Change hardware dependencies there. Regular package updates require only a signed repository update. Rebuild from `rootfs` to include them in a new image.

For new images, `image` reads the DTB path and board arguments from `/usr/share/gaokun3/boot.env`, provided by `gaokun3-support` since 1.0.0-4. If an older build directory lacks this file, rerun `sudo ./build.sh rootfs <distro> <desktop>` before `image`. The builder adds the root UUID, `rw` and Fedora’s `lsm=` argument where applicable. On an installed system, edit `/etc/kernel/cmdline` to customize boot arguments. Installing the optional `gaokun3-el2` package adds a side-by-side `[EL2/KVM]` UKI that strips only `arm64.nopauth` for hardware PAC while keeping the default EL1 entry verbatim. Installing the optional `gaokun3-visor` package switches `\EFI\BOOT\BOOTAA64.EFI` to the touch-enabled Visor graphical boot manager while preserving `systemd-boot` for clean restoration on removal.

[build.env](build.env) contains the bootstrap sources, partition sizes, repository URL, fingerprint and key hash. `board/` holds image-specific policy. Ubuntu and Debian each use one userspace index alongside the shared APT index. Fedora verifies metadata and packages. Arch uses a temporary build keyring and initializes its own keyring on first boot. No network upgrade runs at first boot. Create the user account on the device. Images contain no preset password or SSH host keys.

## GitHub Actions and verification

[Build Gaokun3 Image](https://github.com/gaokun3/build/actions/workflows/build-image.yml) defaults to Ubuntu GNOME with `publish_release` off. Choose `all` for either dimension to expand it, or both for eight images. Matching input changes on main build all eight. Documentation alone does not trigger builds.

Each job verifies SHA256 and tests the compressed stream. Each artifact includes `*.img.zst`, `*.sha256`, `*.manifest.txt` and `*.packages.txt`. The manifest records the builder commit, kernel, source and inventory hash. The inventory records installed versions because both upstream and project repositories change over time. Run `sha256sum -c` against the checksum file after decompressing with `zstd -dk` and retaining the compressed image. Local outputs are in `out/artifacts/`.

For updates on an existing system, follow the [repository guide](https://github.com/gaokun3/repo#readme). Mount `/boot/efi` and keep a working kernel, modules and UKI. Before releasing, test boot, fallback, suspend, networking, audio, USB-C, cameras, touch, pen, fingerprint, sensors and VA-API on hardware. Manual publication rebuilds and uploads each result independently. Use a fresh tag to avoid replacing assets and verify all 32 files for a full release.
