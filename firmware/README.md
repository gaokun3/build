# Firmware Sources and Scope

This repository does not store binary firmware blobs. During `image` assembly, `scripts/image.sh` fetches only the kernel firmware listed in [`manifest.tsv`](manifest.tsv) from [`gaokun3-dev/android_vendor_huawei_gaokun3`](https://github.com/gaokun3-dev/android_vendor_huawei_gaokun3) at the commit pinned in `build.env`, verifies each file's SHA-256 checksum, and installs it under `/usr/lib/firmware/`.

Upstream provenance and extraction details are documented in [`gaokun3-dev/android_device_huawei_gaokun3`](https://github.com/gaokun3-dev/android_device_huawei_gaokun3) (`firmware/README.md`, `hexagonrpcd-root/README.md`, `proprietary-files.txt`).

## Classification of Upstream Vendor Files

1. **Kernel firmware (installed by default — see `manifest.tsv`)**
   - Adreno 690 GPU microcode (`qcom/a660_{sqe.fw,gmu.bin}`) and zap shader (`qcom/sc8280xp/HUAWEI/gaokun3/qcdxkmsuc8280.mbn`)
   - WCN6855 Bluetooth (`qca/wcnhpbtfw21.tlv`, `qca/wcnhpnv21g.bin`)
   - WCN6855 Wi-Fi (`ath11k/WCN6855/hw2.0/{amss,board-2,m3,regdb}.bin`, plus `hw2.1 -> hw2.0` symlink; `board-2.bin` includes the `qmi-chip-id=18` alias for `HW_GK3`)
   - SC8280XP remoteprocs and video codec (`qcom/sc8280xp/HUAWEI/gaokun3/{qcadsp,qccdsp,qcslpi,qcvss}8280.mbn`)
   - AudioReach topology (`qcom/sc8280xp/HUAWEI/gaokun3/audioreach-tplg.bin`, plus `SC8280XP-HUAWEI-GAOKUN3-tplg.bin` symlink)
   - `pd-mapper` service maps (`qcom/sc8280xp/HUAWEI/gaokun3/{adspr,adspua,battmgr,cdspr}.jsn`)

2. **Sensor configuration (not installed yet)**
   - `proprietary/vendor/etc/hexagonrpcd-root/` (`dsp/sdsp/RSCS.bin`, `sensors/sns_reg.conf`, `sensors/config/*.json`, `socinfo/*`)
   - Used by `hexagonrpcd` to serve SLPI sensor configs. Kept separate from kernel firmware until Linux desktop sensor integration is added.

3. **Android-only and excluded files (never installed in Linux desktop images)**
   - `proprietary/vendor/firmware/fingerpr.mbn` and `gaokun3-goodix-cfg.bin` (Android fingerprint HAL / TA)
   - `proprietary/vendor/etc/gaokun3-face/` (Android face unlock models)
   - `proprietary/vendor/etc/gk3denoise/` (Android noise suppression model)
   - `proprietary/vendor/etc/micarray/hdrec_bf_data.bin` (Android micarray beamformer weights)
   - `proprietary/vendor/lib64/soundfx/libhw_histen_processing.so` (Android Bionic shared library)

## Redistribution Policy

Files whose redistribution license is not confirmed must not be committed to this repository or published in public release artifacts.
