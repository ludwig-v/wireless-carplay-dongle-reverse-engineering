#!/bin/bash
# Adapts a vendor U2W rootfs with a Broadcom BCM4335/BCM4354 radio to the Linux 6.18 kernel built with
# broadcom/bcm4335.config. Called by tools/update_flash_dump.sh (ROOTFS_HOOK=...) on the extracted rootfs,
# after the new module tree is installed and before mkfs.jffs2.
#
# usage: rootfs_hook_bcm.sh <rootfs-dir> <kernel-release>
#
# Changes (each one checks that the vendor text it replaces is there, and stops the build otherwise):
#  1. init_bluetooth_wifi.sh, hotspot branch for 0x4335/0x4354: modprobe brcmfmac instead of insmod bcmdhd,
#     using the vendor firmware/nvram (linked at first boot under the names brcmfmac requests).
#     The `wl vhtmode 0` line (bcmdhd private ioctl) is dropped; 802.11ac is turned off in hostapd.conf instead.
#  2. attach_bluetooth.sh: `modprobe hci_uart` (new kernel module) instead of the 3.14 hci_uart.ko from the
#     vendor archive. brcm_patchram_plus and hcid are unchanged.
#  3. hostapd.conf: ieee80211ac / require_vht commented out (same result as the vendor's `wl vhtmode 0`).
#  4. /script/hotplug.sh + one line in /etc/init.d/rcS: rename the car link eth0 -> usb0 (see hotplug.sh).
#
# Station-mode units (with /usr/sbin/wpa_supplicant) are not handled.
set -euo pipefail
R=$1; KR=$2
HERE=$(cd "$(dirname "$0")" && pwd)
say() { echo "  bcm hook: $*"; }
die() { echo "bcm hook: $*" >&2; exit 1; }

test -d "$R/lib/modules/$KR" || die "module tree for $KR not installed (run with INSTALL_MODULE_TREE=1)"
for m in brcmfmac brcmutil hci_uart; do
    find "$R/lib/modules/$KR" -name "$m.ko" | grep -q . || die "$m.ko missing from the module tree"
done
test ! -e "$R/usr/sbin/wpa_supplicant" || die "this unit has wpa_supplicant (station mode); not handled"

python3 - "$R" <<'PY'
import re, sys
root = sys.argv[1]

def load(p): return open(root + p).read()
def save(p, s): open(root + p, 'w').write(s)

# 1. Wi-Fi driver, hotspot branch of the 0x4354/0x4335 block only
p = '/script/init_bluetooth_wifi.sh'; s = load(p)
start = s.find('"$sdioCardID" == "0x4335" ]; then')
end = s.find('elif [ "$sdioCardID" == "0x4358"', start)
if start < 0 or end < 0: sys.exit("bcm hook: 0x4335 block not found in " + p)
block = s[start:end]
old = re.compile(
    r'(\t+)test -e /tmp/bcmdhd\.ko && insmod /tmp/bcmdhd\.ko firmware_path=/lib/firmware/bcm/\$bcmWiFiFirmware '
    r'nvram_path=/lib/firmware/bcm/\$bcmWiFiConfig\n(?:\t+wl vhtmode 0[^\n]*\n)?')
hits = old.findall(block)
if len(hits) != 1: sys.exit("bcm hook: expected one hotspot bcmdhd load in the 0x4335 block, found %d" % len(hits))
def new(m):
    t = m.group(1)
    return (
        f"{t}# Linux 6.18: open brcmfmac driver with the vendor firmware/nvram\n"
        f"{t}bcmChip=${{sdioCardID#0x}}; mkdir -p /lib/firmware/brcm\n"
        f"{t}test -L /lib/firmware/brcm/brcmfmac$bcmChip-sdio.bin || ln -sf ../bcm/$bcmWiFiFirmware /lib/firmware/brcm/brcmfmac$bcmChip-sdio.bin\n"
        f"{t}test -L /lib/firmware/brcm/brcmfmac$bcmChip-sdio.txt || ln -sf ../bcm/$bcmWiFiConfig /lib/firmware/brcm/brcmfmac$bcmChip-sdio.txt\n"
        f"{t}modprobe brcmfmac\n"
        f"{t}bcmWait=0; while [ ! -e /sys/class/net/wlan0 ] && [ $bcmWait -lt 50 ]; do sleep 0.1; bcmWait=$((bcmWait + 1)); done\n")
s = s[:start] + old.sub(new, block) + s[end:]
save(p, s)
print("  bcm hook: init_bluetooth_wifi.sh: bcmdhd -> brcmfmac (hotspot branch)")

# 2. Bluetooth UART driver
p = '/script/attach_bluetooth.sh'; s = load(p)
a = 'test -e /tmp/hci_uart.ko && insmod /tmp/hci_uart.ko'
n = s.count(a)
if n != 3: sys.exit("bcm hook: expected 3 hci_uart loads in %s, found %d" % (p, n))
save(p, s.replace(a, 'modprobe hci_uart'))
print("  bcm hook: attach_bluetooth.sh: modprobe hci_uart (3 places)")

# 3. hostapd: 802.11ac off
p = '/etc/hostapd.conf'; s = load(p)
s2, n = re.subn(r'(?m)^(ieee80211ac=1|require_vht=1)$', r'#\1', s)
if not re.search(r'(?m)^ieee80211n=1$', s2): sys.exit("bcm hook: hostapd.conf has no ieee80211n=1")
save(p, s2)
print("  bcm hook: hostapd.conf: 802.11ac off (%d lines)" % n)

# 4. hotplug helper hook in rcS
p = '/etc/init.d/rcS'; s = load(p)
a = 'mdev -s\n'
if s.count(a) != 1: sys.exit("bcm hook: expected one 'mdev -s' in " + p)
if 'hotplug.sh' not in s:
    s = s.replace(a, a + 'test -x /script/hotplug.sh && echo /script/hotplug.sh > /proc/sys/kernel/hotplug\n')
save(p, s)
print("  bcm hook: rcS: hotplug helper after mdev -s")
PY

install -m 0755 "$HERE/hotplug.sh" "$R/script/hotplug.sh"
say "installed /script/hotplug.sh"
say "done"
