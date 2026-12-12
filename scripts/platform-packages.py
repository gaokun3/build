#!/usr/bin/env python3
"""Validate artifact manifests and install runtime packages, never headers."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def validate(directory, distro, commit, firmware, kernel_release, firmware_version, support_version):
    fmt = {"ubuntu": "deb", "debian": "deb", "fedora": "rpm", "arch": "arch"}[distro]
    manifest = json.loads((directory / "manifest.json").read_text())
    if manifest["format"] != fmt or manifest["kernel_commit"] != commit or manifest["firmware_commit"] != firmware:
        raise ValueError("Platform artifact format/source pins do not match build.env")
    kver = manifest["kernel_release"]
    if kver != kernel_release or not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-rc[0-9]+)?-gaokun3-[0-9]+", kver):
        raise ValueError("Unexpected kernel release")
    suffix = kver.replace("-gaokun3-", "-")
    names = {
        "deb": {"firmware": "firmware-gaokun3", "support": "gaokun3-support", "kernel": "linux-image-" + kver,
                "modules": "linux-modules-" + kver, "tracking": "linux-gaokun3"},
        "rpm": {"firmware": "gaokun3-firmware", "support": "gaokun3-support", "kernel": "kernel-gaokun3-core",
                "modules": "kernel-gaokun3-modules", "tracking": "kernel-gaokun3"},
        "arch": {"firmware": "linux-firmware-gaokun3", "support": "gaokun3-support",
                 "kernel": "linux-gaokun3-runtime-" + suffix, "tracking": "linux-gaokun3"},
    }[fmt]
    extension = {"deb": ".deb", "rpm": ".rpm", "arch": ".pkg.tar.zst"}[fmt]
    selected = {}
    version, revision = kver.split("-gaokun3-")
    kernel_version = version.replace("-rc", "rc" if fmt == "arch" else "~rc") + "-" + revision
    native_arch = {"deb": "arm64", "rpm": "aarch64", "arch": "aarch64"}[fmt]
    data_arch = {"deb": "all", "rpm": "noarch", "arch": "any"}[fmt]
    for package in manifest["packages"]:
        role = package["role"]
        if role in ("headers", "headers-tracking"):
            if package["install"]:
                raise ValueError("Headers must not be installed by default")
            continue
        if role not in names or role in selected or package["name"] != names[role] or package["install"] is not True:
            raise ValueError("Invalid runtime package selection: " + repr(package))
        expected_version = {"firmware": firmware_version, "support": support_version}.get(role, kernel_version)
        expected_arch = data_arch if role in ("firmware", "support") else native_arch
        if package["version"] != expected_version or package["architecture"] != expected_arch:
            raise ValueError("Platform package version/architecture mismatch: " + package["name"])
        name = package["file"]
        if Path(name).name != name or not name.endswith(extension):
            raise ValueError("Invalid package filename")
        path = directory / name
        if path.is_symlink() or not path.is_file():
            raise FileNotFoundError(path)
        with path.open("rb") as f:
            actual = hashlib.file_digest(f, "sha256").hexdigest()
        if actual != package["sha256"] or path.stat().st_size != package["size"]:
            raise ValueError("Package integrity failure: " + name)
        selected[role] = path
    if set(names) != set(selected):
        raise ValueError("Incomplete runtime package set")
    return kver, list(selected.values())


def install(root, distro, packages):
    if not (root / "etc/os-release").exists() or root == Path("/"):
        raise ValueError("A separate target rootfs is required")
    (root / "tmp").mkdir(exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix="gaokun3-platform-", dir=root / "tmp"))
    tmp.chmod(0o755)
    backups = []
    try:
        args = []
        for package in packages:
            target = tmp / package.name
            shutil.copyfile(package, target)
            target.chmod(0o644)
            args.append("/" + str(target.relative_to(root)))
        # Temporarily supply build-host DNS and suppress daemon starts.
        for relative, content, mode in (
            ("etc/resolv.conf", (Path("/run/systemd/resolve/resolv.conf") if Path("/run/systemd/resolve/resolv.conf").is_file() else Path("/etc/resolv.conf")).read_bytes(), 0o644),
            ("usr/sbin/policy-rc.d", b"#!/bin/sh\nexit 101\n", 0o755),
        ):
            path = root / relative
            backup = tmp / ("backup-" + path.name)
            if path.exists() or path.is_symlink():
                os.replace(path, backup)
            backups.append((path, backup))
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
            path.chmod(mode)
        cmd = ["chroot", str(root), "/usr/bin/env", "LC_ALL=C", "GAOKUN3_UKI_DEFER=1", "DEBIAN_FRONTEND=noninteractive"]
        if distro in ("ubuntu", "debian"):
            subprocess.run(cmd + ["apt-get", "update"], check=True)
            subprocess.run(cmd + ["apt-get", "install", "-y", "--no-install-recommends"] + args, check=True)
            subprocess.run(cmd + ["apt-get", "clean"], check=True)
        elif distro == "fedora":
            subprocess.run(cmd + ["dnf5", "-y", "--setopt=install_weak_deps=False", "install"] + args, check=True)
            subprocess.run(cmd + ["dnf5", "clean", "all"], check=True)
        else:
            # Local CI artifacts are unsigned; validate their manifest before
            # allowing only this local transaction. Keep repository policy intact.
            conf = tmp / "pacman-local.conf"
            original = (root / "etc/pacman.conf").read_text()
            if "[options]" not in original:
                raise ValueError("pacman configuration has no [options]")
            lines = original.splitlines()
            lines = [line for line in lines if not re.match(r"^\s*LocalFileSigLevel\s*=", line)]
            i = lines.index("[options]")
            lines.insert(i + 1, "LocalFileSigLevel = Never")
            conf.write_text("\n".join(lines) + "\n")
            conf.chmod(0o644)
            subprocess.run(cmd + ["pacman", "--config", "/" + str(conf.relative_to(root)), "-U", "--noconfirm"] + args, check=True)
    finally:
        for path, backup in reversed(backups):
            path.unlink(missing_ok=True)
            if backup.exists() or backup.is_symlink():
                os.replace(backup, path)
        shutil.rmtree(tmp)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["check", "install"])
    p.add_argument("directory", type=Path)
    p.add_argument("distro", choices=["ubuntu", "debian", "fedora", "arch"])
    p.add_argument("kernel_commit")
    p.add_argument("firmware_commit")
    p.add_argument("kernel_release")
    p.add_argument("firmware_version")
    p.add_argument("support_version")
    p.add_argument("--root", type=Path)
    a = p.parse_args()
    kver, pkgs = validate(a.directory.resolve(), a.distro, a.kernel_commit, a.firmware_commit, a.kernel_release, a.firmware_version, a.support_version)
    if a.action == "install":
        if a.root is None:
            p.error("--root required for install")
        install(a.root.resolve(), a.distro, pkgs)
    else:
        print(kver)


if __name__ == "__main__":
    main()
