# Desktop kernel migration (2026-12-12)

## Source pins

- Upstream desktop: `gaokun3-dev/linux`, `dc3f5e86318a138f5dac0ec10de7f3bfe20f8fa4`.
- Linear integration: `gaokun3/linux:desktop-integration`, `4b316f81eb1a3ceb8cc66327746c4ce956fd4311`.
- Integrated dev: `4b316f81eb1a3ceb8cc66327746c4ce956fd4311` (linear desktop-based history; same source tree as the previous integration merge). The original dev history is retained on the backup branch below.
- Previous dev: `7ab9f2ba2a6f3d958a67f8adb9cdf268e0c3e003`, also on `backup/dev-before-desktop-sync-20261212`.
- Adapted libfprint source: `50372c2d3374d0d39d5721b9e0654bf243aa537f`.
- Updated userspace package recipes: `gaokun3/packages` commit `03acb5b0de305bddd64c45774f9633bf56fdba41`.

The kernel is Linux 7.4-rc6 with the desktop defconfig, retaining the original Iris encoder controls used by qcom-va-driver 1.2.0 and the Goodix-first fallback for old libfprint binaries. It retains the old modular camera prober and existing camera modules-load file because CCI and the sensor drivers are modular. The local version is now `-gaokun3-desktop` so the old kernel and modules can coexist. Desktop's FastRPC UAF fix, QSEECOM cache alias fix, Adreno ACD and DW9714 focus improvements are inherited. The old DP post-enable-on-HPD change is intentionally not reapplied due to the reported atomic-disable race.

The existing `PACKAGES_RELEASE` and SHA256 values are deliberately unchanged: the old libfprint remains compatible with the kernel fallback. Build and verify the new package artifacts before updating these four checksums and the release tag together. Do not remove the fallback until the installed user base no longer needs it.

## Regression checks before release

- Build kernel, modules, DTB and UKI with `./build.sh kernel` and the normal rootfs/image stages; inspect the resulting .config and confirm distinct kernelrelease.
- Test cold boot from NVMe/USB, Wi-Fi/Bluetooth, sound, brightness, touchscreen/pen, battery/lid, rotation and repeated s2idle/resume.
- Test both camera variants where available; check for CCI/MCLK probe timeouts and front/rear capture, autofocus and repeated open/close.
- Test Goodix enrollment and verification using both old package and updated libfprint; repeat failed-open/reopen and suspend/resume. For a different GPIO controller numbering, identify the device with label `f100000.pinctrl` and 230 lines, then set `FP_GAOKUN3_GPIOCHIP` in fprintd's systemd drop-in and allow the matching device path. Do not bypass the driver label check.
- Use `vainfo`, real H.264/HEVC decoding and CQP/CBR/VBR encoding tests; confirm output validity and bitrate/QP behavior, not merely the presence of V4L2 controls.
- Test audio on both USB-C DisplayPort outputs, repeated HPD replug and suspend/resume; do not reintroduce the unguarded post-enable call if jack state is lost.
- Exercise DSP/rotation and repeated remoteproc stop/start where appropriate; monitor kernel warnings, GPU/thermal behavior and standby power.

## Rollback

Keep the previous UKI/DTB/initramfs/modules installed. Select the previous UKI in systemd-boot if the new kernel regresses. To rebuild the old image, use a separate WORKDIR and restore the previous KERNEL_COMMIT in build.env. The old dev commit and backup ref remain available.

Source integration is verified by Git comparison; kernel build, package builds, and physical hardware regression tests are still pending.
