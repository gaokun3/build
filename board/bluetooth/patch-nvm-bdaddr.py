#!/usr/bin/env python3
"""Patch the stable per-device BDADDR into the QCA WCN6855 NVM firmware."""

import fcntl
import hashlib
import os
import re
import shutil
import struct
import sys
import tempfile
from pathlib import Path

FIRMWARE_DIR = Path("/usr/lib/firmware/qca")
NVM_PATTERNS = (
    "wcnhpnv21g.bin",
    "hpnv21g.*",
)
SKIP_SUFFIXES = (".orig", ".zst", ".xz", ".gz")
SERIAL_PATH = Path("/sys/class/dmi/id/product_serial")
MACHINE_ID_PATH = Path("/etc/machine-id")
LOCK_PATH = Path("/run/gaokun-bluetooth-nvm.lock")
PLACEHOLDER_SERIALS = {
    "default string",
    "unknown",
    "none",
    "to be filled by o.e.m.",
}
BD_ADDR_TAG_ID = 2
TLV_HEADER_SIZE = 4
ENTRY_HEADER_SIZE = 12
BD_ADDR_LEN = 6


def parse_nvm_find_bdaddr(data):
    """Return the validated offset of the BDADDR TLV payload."""
    if len(data) < TLV_HEADER_SIZE:
        return None

    header = struct.unpack_from("<I", data, 0)[0]
    kind = header & 0xFF
    length = header >> 8
    offset = TLV_HEADER_SIZE
    if offset + length > len(data):
        return None
    outer_end = offset + length

    if kind == 4:
        if length < TLV_HEADER_SIZE:
            return None
        header = struct.unpack_from("<I", data, offset)[0]
        kind = header & 0xFF
        length = header >> 8
        offset += TLV_HEADER_SIZE

    if kind != 2 or offset + length > outer_end:
        return None

    end = offset + length
    found = None
    while offset < end:
        if offset + ENTRY_HEADER_SIZE > end:
            return None
        tag_id, tag_len = struct.unpack_from("<HH", data, offset)
        payload = offset + ENTRY_HEADER_SIZE
        if payload + tag_len > end:
            return None
        if tag_id == BD_ADDR_TAG_ID:
            if tag_len != BD_ADDR_LEN or found is not None:
                return None
            found = payload
        offset = payload + tag_len

    return found


def generate_bdaddr(seed):
    """Generate a locally-administered unicast address from the seed."""
    digest = hashlib.md5(seed.encode("utf-8")).digest()
    first = (digest[0] | 0x02) & 0xFE
    return bytes([first, *digest[1:BD_ADDR_LEN]])


def read_seed():
    try:
        serial = SERIAL_PATH.read_text(encoding="utf-8").strip()
    except OSError:
        serial = ""
    if serial and serial.lower() not in PLACEHOLDER_SERIALS:
        return serial

    try:
        machine_id = MACHINE_ID_PATH.read_text(encoding="utf-8").strip()
    except OSError:
        machine_id = ""
    if re.fullmatch(r"[0-9a-f]{32}", machine_id) and machine_id != "0" * 32:
        return "machine-id:" + machine_id

    raise ValueError("A unique hardware serial or initialized /etc/machine-id is required")


def iter_nvm_files():
    """Yield resolved, uncompressed QCA NVM files inside FIRMWARE_DIR."""
    if not FIRMWARE_DIR.exists():
        return
    root = FIRMWARE_DIR.resolve()
    seen = set()

    for pattern in NVM_PATTERNS:
        for path in sorted(FIRMWARE_DIR.glob(pattern)):
            if path.name.endswith(SKIP_SUFFIXES) or not path.is_file():
                continue
            resolved = path.resolve(strict=True)
            if resolved.parent != root:
                raise ValueError(f"Firmware link escapes qca directory: {path}")
            if resolved in seen:
                continue
            seen.add(resolved)
            yield resolved


def patch_file(path, desired_addr):
    """Atomically patch one firmware file if the stored address differs."""
    data = bytearray(path.read_bytes())
    offset = parse_nvm_find_bdaddr(data)
    if offset is None:
        return False

    desired_fw_addr = desired_addr[::-1]
    if data[offset:offset + BD_ADDR_LEN] == desired_fw_addr:
        return False

    backup = path.with_name(path.name + ".orig")
    if backup.is_symlink():
        raise ValueError(f"Refusing symlink backup: {backup}")
    if not backup.exists():
        with backup.open("xb") as output:
            output.write(data)
        shutil.copystat(path, backup)

    data[offset:offset + BD_ADDR_LEN] = desired_fw_addr
    stat = path.stat()
    fd, tmp_path = tempfile.mkstemp(prefix=".gaokun-nvm-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
        shutil.copystat(path, tmp_path)
        if os.geteuid() == 0:
            os.chown(tmp_path, stat.st_uid, stat.st_gid)
        os.replace(tmp_path, path)
    finally:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
    return True


def main():
    if os.geteuid() != 0:
        print("Error: must run as root", file=sys.stderr)
        sys.exit(1)

    with LOCK_PATH.open("a", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        candidates = list(iter_nvm_files())
        valid_files = [
            path for path in candidates
            if parse_nvm_find_bdaddr(path.read_bytes()) is not None
        ]
        if not valid_files:
            print("Error: no supported QCA NVM files found", file=sys.stderr)
            sys.exit(1)

        desired_addr = generate_bdaddr(read_seed())
        changed = sum(1 for path in valid_files if patch_file(path, desired_addr))
        bdaddr_str = ":".join(f"{b:02X}" for b in desired_addr)
        print(f"Prepared {len(valid_files)} NVM files ({changed} changed), BDADDR {bdaddr_str}")


if __name__ == "__main__":
    main()
