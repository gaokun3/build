# AGENTS.md

## Scope and Principles

- Keep the repository simple, direct, and easy for humans to read and debug.
- Before adding scripts, services, hooks, dependencies or CI jobs, check that they address a demonstrated problem. Prefer the smallest maintainable change; defer speculative automation. Arch Linux ARM is rolling, so use the current HTTPS bootstrap and normal distribution package verification.
- Prefer distro packages, standard tools, and distro defaults over custom overrides.
- Do not introduce extra image-building frameworks (such as `mkosi`) or macOS workarounds.
- Do not create empty directories, unused abstractions, or speculative scaffolding for future distros/packaging formats.
- Never treat a successful build as proof that hardware works on device.

## Repository Layout

- `build.sh`: Single CLI entry point (`platform`, `rootfs`, `image`), shared by local builds and GitHub Actions.
- `build.env`: Pinned upstream commits, URLs, checksums, and partition sizes.
- `scripts/`: Linear stage scripts (`01-platform.sh`, `02-rootfs.sh`, `03-image.sh`).
- `packages/<distro>/<desktop>.txt`: Plain, user-editable package lists.
- Platform packages: consume the pinned independent public kernel, modules, firmware and support releases from `gaokun3/packages`, checking the manifest SHA256 and each package. Do not copy firmware or compile kernels in this repository. Keep Arch bootstrap on the upstream HTTPS latest URL; pin project-owned Release manifests and package checksums.
- `board/`: Image-specific settings only (`firstboot/`, `sddm/`, `selinux/`, `repo/`). Hardware settings belong to native support packages. Configure the signed update repository after local installation. Never ship a private key or the bootstrap Pacman keyring.

## Coding Style

- Use `#!/usr/bin/env bash` with `set -euo pipefail`.
- Write shell scripts top-to-bottom. Avoid nested helper layers, implicit globals, and heavy abstractions; keep functions limited to cleanup traps when needed.
- Always quote variables and keep scripts clean under `shellcheck`.
- Never copy an entire Android vendor tree into Linux images; separate kernel firmware, sensor configs, and Android-only binaries explicitly.
- Image scripts must operate strictly on new image files and never modify host disks or EFI NVRAM.
- Do not preconfigure user passwords, passwordless `sudo`, display scaling, or input method overrides.

## Maintenance

- Use the pinned `gaokun3/linux` desktop-based kernel through its native packages; do not duplicate kernel source, patches, DTS, or defconfigs here.
- Keep manual image defaults at ubuntu and gnome. Expand all in the workflow matrix only. Keep workflows limited to input selection, standard tool setup, the local CLI, and artifacts. Do not hard-code previous CI runs or temporary validation fixtures.
- Keep `README.md` and `AGENTS.md` focused on current usage and rules; do not record changelogs, task history, or development logs in them.
