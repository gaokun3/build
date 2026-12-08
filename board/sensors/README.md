# Gaokun3 Sensor Configuration (`hexagonrpcd`)

This directory contains the SLPI sensor VFS files and systemd configuration under `rootfs/` (mirrored directly into `/`) for `hexagonrpcd` on Huawei MateBook E Go (Gaokun3 / SC8280XP):

- `rootfs/usr/share/gaokun3/hexagonrpcd-root/dsp/sdsp/RSCS.bin`: SLPI companion binary
- `rootfs/usr/share/gaokun3/hexagonrpcd-root/sensors/sns_reg.conf`: SEE registry index
- `rootfs/usr/share/gaokun3/hexagonrpcd-root/sensors/config/*.json`: 26 SEE sensor driver configs (SH3001 accelerometer/gyroscope, TCS3701 ambient light, etc.)
- `rootfs/usr/share/gaokun3/hexagonrpcd-root/sensors/registry/registry`: 0-byte empty registry so SLPI falls back to default-enabled sensors
- `rootfs/usr/share/gaokun3/hexagonrpcd-root/socinfo/*`: SoC/platform identity files
- `rootfs/etc/systemd/system/hexagonrpcd.service.d/gaokun3.conf`: Systemd drop-in configuring Ubuntu's `hexagonrpcd.service` for `/dev/fastrpc-sdsp` (`sdsp`, `-s`, `-R /usr/share/gaokun3/hexagonrpcd-root`)
- `rootfs/etc/modules-load.d/sensors.conf`: Autoloads `fastrpc`

During `image` assembly, `scripts/image.sh` verifies [`SHA256SUMS`](SHA256SUMS), syncs `rootfs/` into the target image, and enables `qrtr-ns.service`, `pd-mapper.service`, and `hexagonrpcd.service` when installed.

On first boot, check `journalctl -u hexagonrpcd` and `qrtr-lookup` to verify SLPI sensor registration. Desktop rotation and ambient light integration (SSC to `net.hadess.SensorProxy`) will be added here in a follow-up step.
