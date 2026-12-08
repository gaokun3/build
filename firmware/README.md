# Local Kernel Firmware

This directory contains only the Linux kernel firmware required by Huawei MateBook E Go (Gaokun3 / SC8280XP), installed under `/usr/lib/firmware/` during `image` assembly after verifying [`SHA256SUMS`](SHA256SUMS).

## Included Files

- `qcom/a660_{sqe.fw,gmu.bin}`: Adreno 690 GPU/GMU microcode (`linux-firmware`)
- `qcom/sc8280xp/HUAWEI/gaokun3/qcdxkmsuc8280.mbn`: GPU zap shader (Huawei Windows driver package)
- `qca/wcnhpbtfw21.tlv`, `qca/wcnhpnv21g.bin`: WCN6855 Bluetooth firmware/NVM (`linux-firmware`)
- `ath11k/WCN6855/hw2.0/{amss,board-2,m3,regdb}.bin` + `hw2.1 -> hw2.0`: WCN6855 Wi-Fi firmware (`linux-firmware`; `board-2.bin` includes the `qmi-chip-id=18` `HW_GK3` alias)
- `qcom/sc8280xp/HUAWEI/gaokun3/{qcadsp,qccdsp,qcslpi,qcvss}8280.mbn`: ADSP, CDSP, SLPI, and Iris/Venus firmware (Huawei Windows driver package)
- `qcom/sc8280xp/HUAWEI/gaokun3/audioreach-tplg.bin` + `SC8280XP-HUAWEI-GAOKUN3-tplg.bin`: AudioReach topology with 4-channel capture enabled (`audioreach-topology`)
- `qcom/sc8280xp/HUAWEI/gaokun3/{adspr,adspua,battmgr,cdspr}.jsn`: `pd-mapper` service maps (Huawei Windows driver package)

## Excluded

Sensor `hexagonrpcd` configs and Android-only userspace components (fingerprint TA/template, face unlock/denoise NPU models, micarray weights, and Android soundfx `.so`) are intentionally excluded from this directory.
