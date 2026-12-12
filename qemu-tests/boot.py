#!/usr/bin/env python3
"""Boot via UEFI first. Boot again with a generic kernel for VM devices."""
from pathlib import Path
from PIL import Image
import os, re, socket, subprocess, sys, time

mode = sys.argv[1]
out = Path('evidence')
log = out / (mode + '.log')
monitor = Path('monitor-' + mode)
base = ['qemu-system-aarch64', '-machine', 'virt,gic-version=3', '-m', '4096', '-smp', '3',
        '-display', 'none', '-serial', 'stdio', '-no-reboot',
        '-monitor', 'unix:' + str(monitor) + ',server=on,wait=off',
        '-drive', 'file=disk.img,if=none,format=raw,snapshot=on,id=disk',
        '-device', 'ramfb' if mode == 'efi' else 'virtio-gpu-pci', '-device', 'qemu-xhci', '-device', 'usb-kbd', '-device', 'usb-tablet']
if os.access('/dev/kvm', os.R_OK | os.W_OK):
    base += ['-accel', 'kvm', '-cpu', 'host']
else:
    base += ['-accel', 'tcg,thread=multi', '-cpu', 'max,pauth=off']
if mode == 'efi':
    base += ['-device', 'nvme,drive=disk,serial=gaokun3', '-nic', 'none']
    if Path('vars.fd').exists():
        base += ['-drive', 'if=pflash,format=raw,readonly=on,file=/usr/share/AAVMF/AAVMF_CODE.fd',
                 '-drive', 'if=pflash,format=raw,file=vars.fd']
    else:
        base += ['-bios', '/usr/share/qemu-efi-aarch64/QEMU_EFI.fd']
    limit = 61
else:
    base += ['-kernel', 'Image', '-initrd', 'initrd', '-device', 'virtio-blk-pci,drive=disk',
             '-device', 'virtio-rng-pci', '-netdev', 'user,id=lan', '-device', 'virtio-net-pci,netdev=lan,romfile=',
             '-append', 'root=/dev/vda2 rootwait rw console=ttyAMA0,115200 earlycon '
             'systemd.show_status=no systemd.wants=qemu-probe.service systemd.mask=serial-getty@ttyAMA0.service loglevel=4']
    if os.environ['DISTRO'] == 'fedora':
        base[-1] += ' lsm=landlock,lockdown,yama,loadpin,safesetid,selinux,integrity,bpf'
    limit = 1010
print(' '.join(base), flush=True)
with log.open('wb') as console:
    proc = subprocess.Popen(base, stdin=subprocess.PIPE, stdout=console)
skipped = False
start = time.monotonic()
last, done, stopped = 0, None, ''
sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.settimeout(4)
def capture(label):
    name = mode + '-' + label
    path = Path(name + '.ppm')
    sock.sendall(('screendump ' + str(path) + '\n').encode())
    time.sleep(1)
    if path.exists() and path.stat().st_size:
        with Image.open(path) as im:
            im.save(out / (name + '.png'))
        path.unlink()
    else:
        print('No framebuffer capture at ' + name, flush=True)
try:
    for _ in range(80):
        if monitor.exists() or proc.poll() is not None: break
        time.sleep(0.25)
    sock.connect(str(monitor))
    targets = [10, 24, 50] if mode == 'efi' else [60, 150, 300, 480, 680]
    while proc.poll() is None:
        elapsed = int(time.monotonic() - start)
        data = log.read_text(errors='replace') if log.exists() else ''
        if mode == 'guest' and not skipped and 'enter the new root password (empty to skip)' in data:
            print('Selecting the systemd-firstboot skip option on the test console', flush=True)
            proc.stdin.write(b'\r')
            proc.stdin.flush()
            skipped = True
        if elapsed >= last + 30:
            last = elapsed
            print(mode, elapsed, 's', repr(data[-230:]) if 'assword' not in data[-550:] else 'first boot prompt', flush=True)
        if targets and elapsed >= targets[0]:
            capture(str(targets.pop(0)))
        if mode == 'guest' and ('GK-FAIL' in data or 'GK-PROBE-DONE' in data or 'Kernel panic' in data):
            if done is None: done = elapsed
            if elapsed - done >= 35: break
        if elapsed >= limit: break
        time.sleep(2)
    if proc.poll() is None:
        capture('end')
        if mode == 'efi':
            sock.sendall(b'info registers\ninfo blockstats\n')
            time.sleep(0.5)
            transcript = sock.recv(64000).decode(errors='replace')
            (out / 'efi-monitor.txt').write_text(transcript)
            for line in transcript.splitlines():
                if 'PC=' in line or 'rd_bytes=' in line: print(line[:240])
        sock.sendall(b'quit\n')
    else:
        stopped = str(proc.returncode)
finally:
    sock.close()
    try: proc.wait(timeout=8)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
data = log.read_text(errors='replace')
if 'Password suggestions:' in data:
    data = re.sub(r'Password suggestions:[^\r\n]*','Password suggestions: [omitted]',data)
    log.write_text(data)
clean = re.sub(r'\x1b\[[0-9;?]*[a-zA-Z]', '', data).replace('\r','')
print(clean[-5400:])
if stopped: print('QEMU exited:', stopped)
if mode == 'efi':
    if 'Boot in 1s' not in clean or 'UEFI QEMU NVMe' not in clean:
        sys.exit('UEFI boot menu not observed')
    print('UEFI boot menu detected. Board kernel startup remains unverified on virt.')
if mode == 'guest':
    markers = ['GK-ROOT-OK','GK-ESP-OK','GK-MULTIUSER-OK','GK-REPO-OK','GK-PROBE-DONE']
    missing = [x for x in markers if x not in data]
    if missing or 'GK-FAIL' in data: sys.exit('Checks failed or missing: ' + str(missing))
