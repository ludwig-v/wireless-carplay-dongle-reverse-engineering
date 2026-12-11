#!/bin/sh
# Kernel hotplug helper for Linux 6.18 on the Carlinkit U2W (installed by rootfs_hook_bcm.sh).
# On 6.18, cdc_ncm names the car's CarPlay USB network link "eth0"; Linux 3.14 named it "usb0", and the vendor
# programs only look at links named ncm*/usb*/wlan*. Without a usb0 link, CarPlayServer gives up and resets the
# box about 17 s after the car connects, and the car then resets its USB port (reboot loop).
# When a network link appears on the car plug (usbotg2 = 2184200.usb), rename it to usb0 and bring it up,
# then hand the event to busybox mdev exactly as before.
if [ "$ACTION" = add ] && [ "$SUBSYSTEM" = net ]; then
  case "$INTERFACE" in
    eth*)
      case "$DEVPATH" in
        *2184200.usb*)
          if [ ! -e /sys/class/net/usb0 ]; then
            /sbin/ip link set dev "$INTERFACE" down 2>/dev/null
            if /sbin/ip link set dev "$INTERFACE" name usb0 2>/dev/null; then
              r=ok; /sbin/ip link set dev usb0 up 2>/dev/null || r="ok, up FAILED"
            else
              r=FAILED; /sbin/ip link set dev "$INTERFACE" up 2>/dev/null
            fi
            echo "$(cut -d' ' -f1 /proc/uptime)s hotplug: rename $INTERFACE -> usb0 $r" >> /tmp/hotplug.log
          fi
          ;;
      esac
      ;;
  esac
fi
exec /sbin/mdev "$@"
