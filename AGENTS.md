# AGENTS.md

## Scope and Principles

- Keep the repository simple, direct, and easy for humans to read and debug.
- Before adding scripts, services, hooks, dependencies or CI jobs, check that they address a demonstrated problem. Prefer the smallest maintainable change; defer speculative automation. Arch Linux ARM is rolling, so use the current HTTPS bootstrap and normal distribution package verification.
- Prefer distro packages, standard tools, and distro defaults over custom overrides.
- Do not introduce extra image-building frameworks (such as `mkosi`) or macOS workarounds.
- Do not create empty directories, unused abstractions, or speculative scaffolding for future distros/packaging formats.
- Never treat a successful build as proof that hardware works on device.

## Repository Layout

- `build.sh rootfs` and `build.sh image` are the only build stages. CI and local builds must use the same commands.
- Keep distro bootstraps, partition sizes, kernel command line and signed source settings in build.env. Never add individual platform or userspace Release downloads here.
- Read only packages/<distro>/common.txt followed by packages/<distro>/<desktop>.txt. Group Gaokun3 packages under their own comment, separated by a blank line from distribution packages. Put hardware dependencies in the gaokun3-userspace recipe in gaokun3/packages.
- Install through signed native repositories. Keep APT suites separate and use a scoped key, DNF package and metadata checks, and Pacman database and package signatures. Exclude bootstrap keyrings from images.
- Defer UKI creation until the new ESP and target cmdline exist. Verify the actual installed kernel, runtime files, package inventory and UKI. Keep desktop and first-boot policy under board/.

## Coding Style

- Use `#!/usr/bin/env bash` with `set -euo pipefail`.
- Write shell scripts top-to-bottom. Avoid nested helper layers, implicit globals, and heavy abstractions; keep functions limited to cleanup traps when needed.
- Always quote variables and keep scripts clean under `shellcheck`.
- Never copy an entire Android vendor tree into Linux images; separate kernel firmware, sensor configs, and Android-only binaries explicitly.
- Image scripts must operate strictly on new image files and never modify host disks or EFI NVRAM.
- Do not preconfigure user passwords, passwordless `sudo`, display scaling, or input method overrides.

## Maintenance

- Use the packaged `gaokun3/linux` desktop-based kernel through its native packages; do not duplicate kernel source, patches, DTS, or defconfigs here.
- Keep manual image defaults at ubuntu and gnome. Expand all in the workflow matrix only. Keep workflows limited to input selection, standard tool setup, the local CLI, and artifacts. Do not hard-code previous CI runs or temporary validation fixtures.
- Keep `README.md` and `AGENTS.md` focused on current usage and rules; do not record changelogs, task history, or development logs in them.
- Keep English as the default and update Simplified Chinese counterparts together when changing documented behavior.
- Keep QEMU checks in qemu-tests/ and the dedicated workflow. Use trusted main image artifacts, test disposable copies, and separate generic-kernel results from board validation.
