#!/usr/bin/env bash
set -euo pipefail
export PAGER=cat SYSTEMD_PAGER=cat
. /etc/os-release
echo "GK-START id=$ID pid1=$(cat /proc/1/comm) arch=$(uname -m) kernel=$(uname -r)"
diagnostics() {
    trap - ERR
    set +e
    systemctl --failed --no-pager --no-legend
    journalctl -b --no-pager -n 15 -u boot-efi.mount -u gaokun3-pacman-init -u NetworkManager
    nmcli device status || true
    cat /etc/resolv.conf
    echo "GK-FAIL line=$1"
    exit 1
}
trap 'diagnostics "$LINENO"' ERR
[[ $(cat /proc/1/comm) = systemd && $(uname -m) = aarch64 ]]
findmnt -no SOURCE,FSTYPE /
[[ -s /etc/machine-id && $(cat /etc/machine-id) =~ ^[0-9a-f]{32}$ ]]
echo 'GK-ROOT-OK machine-id initialized'
grep /boot/efi /etc/fstab
# The nofail ESP mount can finish after local-fs.target. Observe it without
# starting it manually or altering the shipped boot policy.
for i in {1..45}; do
    if mountpoint -q /boot/efi; then break; fi
    sleep 2
done
if [[ -d /var/cache/pacman/pkg ]]; then
    test -z "$(find /var/cache/pacman/pkg -mindepth 1 -print -quit)"
    echo 'GK-CACHE-EMPTY'
fi
if findmnt -no SOURCE,FSTYPE /boot/efi && ls /boot/efi/EFI/Linux/*.efi; then
    echo 'GK-ESP-OK'
else
    journalctl -b --no-pager -u boot-efi.mount || true
    echo 'GK-ESP-ERROR'
    exit 1
fi
for i in {1..145}; do
    if systemctl is-active --quiet multi-user.target; then break; fi
    sleep 2
done
systemctl is-active multi-user.target
echo 'GK-MULTIUSER-OK'
systemctl is-active NetworkManager
if [[ "$ID" = fedora ]]; then
    awk -F: '$1=="root"{print "Fedora root locked:", $2 ~ /^[!*]/ ? "yes" : "unconfirmed"}' /etc/shadow
    getenforce || true
    rpm -q --whatprovides pd-mapper
    rpm -q --requires gaokun3-userspace
    grep -o "lsm=[^ ]*" /proc/cmdline || true
fi
for i in {1..40}; do
    if getent ahostsv4 gaokun3.github.io >/dev/null; then break; fi
    sleep 2
done
nmcli device status || true
getent ahostsv4 gaokun3.github.io
echo 'GK-REPO-START'
case "$ID" in
    ubuntu|debian)
        mkdir -p /run/probe-lists/partial
        opt=(-o Dir::State::lists=/run/probe-lists -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/gaokun3.list -o Dir::Etc::sourceparts=- -o APT::Update::Error-Mode=any -o Acquire::Retries=2)
        timeout 390 apt-get "${opt[@]}" update
        for pkg in linux-gaokun3 gaokun3-userspace gaokun3-sensors-config; do
            apt-cache "${opt[@]}" madison "$pkg" | grep -F gaokun3.github.io
            dpkg-query -W "$pkg"
        done
        ;;
    fedora)
        timeout 270 dnf5 -y --repo=gaokun3 --setopt=gaokun3.skip_if_unavailable=False --refresh repoquery --available kernel-gaokun3 gaokun3-userspace gaokun3-sensors-config > /run/project-packages
        for pkg in kernel-gaokun3 gaokun3-userspace gaokun3-sensors-config; do
            grep "^$pkg-" /run/project-packages
            rpm -q "$pkg"
        done
        ;;
    arch|archarm)
        systemctl show gaokun3-pacman-init.service -p Result -p ExecMainStatus
        test -f /etc/pacman.d/gnupg/gaokun3-ready
        echo 'GK-PACMAN-FIRSTBOOT-OK'
        mkdir /run/gaokun3-db
        { printf '[options]\nArchitecture = aarch64\n'; awk '/^\[gaokun3\]$/{active=1;print;next} /^\[/{active=0} active' /etc/pacman.conf; } > /run/project.conf
        timeout 120 pacman --config /run/project.conf --dbpath /run/gaokun3-db -Sy --noconfirm
        pacman --config /run/project.conf --dbpath /run/gaokun3-db -Sl gaokun3 > /run/project-packages
        for pkg in linux-gaokun3 gaokun3-userspace gaokun3-sensors-config; do
            grep "^gaokun3 $pkg " /run/project-packages
            pacman -Q "$pkg"
        done
        ;;
    *) echo "GK-FAIL unexpected distro $ID"; exit 1 ;;
esac
echo 'GK-REPO-OK'
for i in {1..30}; do
    if systemctl is-active --quiet display-manager.service || systemctl is-active --quiet plasma-setup.service || [[ $(systemctl show -p SubState --value gaokun3-firstboot-user.service) == start ]]; then break; fi
    sleep 2
done
echo 'GK-DESKTOP-STATE'
systemctl show display-manager.service gaokun3-firstboot-user.service plasma-setup.service graphical.target -p Id -p LoadState -p ActiveState -p SubState -p Result
systemctl --failed --no-pager --no-legend
ps -eo comm | grep -E 'gdm|sddm|plasma|gnome|kwin|firstboot' || true
for unit in pd-mapper.service tuned.service fwupd-refresh.service systemd-modules-load.service speech-dispatcherd.service; do
    if systemctl is-failed --quiet "$unit"; then
        journalctl -b --no-pager -n 12 -u "$unit" || true
    fi
done
journalctl -b --no-pager -n 6 -u boot-efi.mount || true
echo 'GK-PROBE-DONE'
