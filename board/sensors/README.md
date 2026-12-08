# Gaokun3 Sensor Configuration (`hexagonrpcd`)

This directory contains the SLPI sensor VFS files and systemd drop-in for `hexagonrpcd` on Huawei MateBook E Go (Gaokun3 / SC8280XP):

- `hexagonrpcd-root/dsp/sdsp/RSCS.bin`: SLPI companion binary
- `hexagonrpcd-root/sensors/sns_reg.conf`: SEE registry index
- `hexagonrpcd-root/sensors/config/*.json`: 26 SEE sensor driver configs (SH3001 accelerometer/gyroscope, TCS3701 ambient light, etc.)
- `hexagonrpcd-root/sensors/registry/registry`: 0-byte empty registry so SLPI falls back to default-enabled sensors
- `hexagonrpcd-root/socinfo/*`: SoC/platform identity files
- `hexagonrpcd-gaokun3.conf`: Systemd drop-in installed to `/etc/systemd/system/hexagonrpcd.service.d/gaokun3.conf` (`/dev/fastrpc-sdsp`, `sdsp`, `-s`, `-R /usr/share/gaokun3/hexagonrpcd-root`)

During `image` assembly, `scripts/03-image.sh` verifies [`SHA256SUMS`](SHA256SUMS), installs `hexagonrpcd-root/` to `/usr/share/gaokun3/hexagonrpcd-root/`, installs the drop-in, and enables `qrtr-ns.service`, `pd-mapper.service`, and `hexagonrpcd.service` when installed (`fastrpc` is autoloaded via `board/modules/modules-load.d/sensors.conf`).

On first boot, check `journalctl -u hexagonrpcd` and `qrtr-lookup` to verify SLPI sensor registration. Desktop rotation and ambient light integration (SSC to `net.hadess.SensorProxy`) will be added here in a follow-up step.
