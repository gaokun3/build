# Gaokun3 Sensor Configuration (`hexagonrpcd-root`)

This directory contains the SLPI sensor VFS files served via FastRPC (`hexagonrpcd`) for the Huawei MateBook E Go (Gaokun3 / SC8280XP):

- `hexagonrpcd-root/dsp/sdsp/RSCS.bin`: SLPI companion binary
- `hexagonrpcd-root/sensors/sns_reg.conf`: SEE registry index
- `hexagonrpcd-root/sensors/config/*.json`: 26 SEE sensor driver configs (SH3001 accelerometer/gyroscope, TCS3701 ambient light, etc.)
- `hexagonrpcd-root/sensors/registry/registry`: 0-byte empty registry so SLPI falls back to default-enabled sensors
- `hexagonrpcd-root/socinfo/*`: SoC/platform identity files

During `image` assembly, `scripts/image.sh` verifies [`SHA256SUMS`](SHA256SUMS) and installs `hexagonrpcd-root/` to `/usr/share/gaokun3/hexagonrpcd-root/`.

Desktop rotation and ambient light integration (`hexagonrpcd` service + SSC to `net.hadess.SensorProxy` bridge) will be added here in a follow-up step.
