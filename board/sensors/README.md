# Gaokun3 sensor companion binary

The image still supplies the same hash-checked SLPI companion, RSCS.bin.
The FastRPC drop-in, SSC/SoC configuration and udev rule are installed
in the rootfs by the pinned gaokun3-sensors-config package from
[gaokun3/packages](https://github.com/gaokun3/packages). The image still
chooses which services to enable. Local /etc overrides are not removed.

When moving from an old checkout, rebuild rootfs once before image assembly.
On hardware, check journalctl -u hexagonrpcd and the SSC sensor readings;
package installation alone does not validate hardware.
