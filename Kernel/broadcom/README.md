# Broadcom BCM4335 / BCM4354 units

Many U2W units ship with a Broadcom SDIO radio (Murata module, SDIO ID `0x4335`) instead of the Realtek
RTL8822BS. The vendor Wi-Fi driver for these (`bcmdhd`) only exists as a binary for Linux 3.14, but the
board wiring is the same as the Realtek units (Wi-Fi on usdhc1 with `WL_REG_ON` on GPIO1_IO05, Bluetooth on
UART3), so the 6.18 port runs on them with the open `brcmfmac` driver and the **vendor's own firmware files**.

No device tree change is needed.

## Tested

- Carlinkit U2W, i.MX6ULL rev 1.1, BCM4335 (SDIO `02d0:4335`), vendor firmware 2023.10.31.1425.
- Kernel: this bundle on NXP linux-imx 6.18.37 (`6e694eda`), config = `config/imx6ull-carlinkit-6.18.config`
  + `bcm4335.config`.
- Wireless CarPlay with the vendor programs (ARMadb-driver, AppleCarPlay, bluetoothDaemon, hostapd) in a Jeep
  Wrangler (Uconnect), test runs and drives: phone joins the hotspot over Bluetooth, HNP role swap, CarPlay
  video, audio and touch.
- `brcmfmac` loads the vendor `BCM4335B0` firmware (6.37.4) and nvram unchanged; Bluetooth comes up through the
  vendor `brcm_patchram_plus` path (`.hcd` patch + H4 line discipline).
- BCM4354 (`0x4354`) uses the same script branch and is handled the same way, but is **untested**.
- The rootfs hook below was checked against the stock U2W 2023.10.31.1425 and 2023.12.28.1212 scripts; the
  combined image was built with it, but the exact files in this folder were tested on hardware in an
  equivalent earlier form, not byte-for-byte.

## Build

```sh
# kernel: base config + Broadcom fragment
cp config/imx6ull-carlinkit-6.18.config "$B/.config"
scripts/kconfig/merge_config.sh -m -O "$B" "$B/.config" /path/to/Kernel/broadcom/bcm4335.config
make O="$B" ARCH=arm CROSS_COMPILE=arm-linux-gnueabi- olddefconfig
make O="$B" ARCH=arm CROSS_COMPILE=arm-linux-gnueabi- -j"$(nproc)" zImage dtbs modules

# image: install the module tree, skip the Realtek-only pieces, run the hook
KERNEL_MTDPARTS_DEVICE=21e0000.spi \
KERNEL_BOOT_MODULES='drivers/net/usb/cdc_ncm.ko drivers/usb/gadget/function/f_ptp.ko drivers/usb/gadget/legacy/g_iphone.ko' \
INSTALL_MODULE_TREE=1 REQUIRE_RTL8822_ARCHIVE=0 \
ROOTFS_HOOK=/path/to/Kernel/broadcom/rootfs_hook_bcm.sh \
tools/update_flash_dump.sh <your-dump.bin> "$B/arch/arm/boot/zImage" "$B" <output.bin>
```

`KERNEL_MTDPARTS_DEVICE=21e0000.spi` is required with the 6.18 DTB (as in the main README). Without it the
kernel finds no flash partitions, cannot mount the root filesystem and hangs with no USB, LED or hotspot;
only an external SPI programmer brings the unit back.

## What `rootfs_hook_bcm.sh` changes

1. `init_bluetooth_wifi.sh` (hotspot branch of the `0x4354`/`0x4335` block): `modprobe brcmfmac` instead of
   `insmod bcmdhd.ko`. On first boot it links the vendor firmware and nvram as
   `/lib/firmware/brcm/brcmfmac4335-sdio.{bin,txt}` (`4354` on those units). The `wl vhtmode 0` line is dropped
   (bcmdhd private ioctl).
2. `attach_bluetooth.sh`: `modprobe hci_uart` instead of the 3.14 `hci_uart.ko` from the vendor archive.
3. `hostapd.conf`: `ieee80211ac` / `require_vht` commented out, which is what `wl vhtmode 0` did with bcmdhd.
4. `/script/hotplug.sh` + one line in `/etc/init.d/rcS`: renames the car's USB network link from `eth0` to
   `usb0` (see below).

Station-mode units (`/usr/sbin/wpa_supplicant` present) are not handled; the hook stops.

## Findings that may also matter for Realtek units

- **Car link name.** On 6.18 `cdc_ncm` named the car's CarPlay network link `eth0` after the HNP role swap
  (3.14: `usb0`). The vendor programs only look at `ncm*`/`usb*`/`wlan*`, so CarPlayServer never saw the link,
  reset the box ~17 s after the car connected, and the car then reset its USB port (reboot loop). Renaming is
  not enough: the link must also be brought up, or there is a race (`hotplug.sh` does both).
- **`CONFIG_DEBUG_FS` must stay on.** ARMadb-driver checks `/sys/kernel/debug/mmc0/mmc0:0001/state`; without
  it it never logs BoxUUID / "start wifi" / EnsureBluetoothUp, and the phone never connects.
- **`CONFIG_BT=m` needs `CONFIG_BT_RFCOMM=m`.** With `BT=m` and `RFCOMM=y`, kbuild silently drops RFCOMM; the
  iPhone then cannot fetch the Wi-Fi details over Bluetooth.
- **hostapd `country_code` with brcmfmac.** Adding `country_code=` makes hostapd wait ~5 s for a channel list
  update that brcmfmac never sends ("Channel list update timeout"). The vendor `hostapd.conf` has none; keep it
  that way. With HT40 hostapd also does a ~4 s neighbour scan before the AP is up; `ht_capab=[SHORT-GI-20]`
  (HT20) brings the AP up in well under a second if start-up time matters.
- **cdc_ncm `SET_NTB_INPUT_SIZE`.** The 3.14 driver never sent it; on 6.18 the car took ~1 s to answer it
  during the role swap. Skipping it when the device's `dwNtbInMaxSize` is already acceptable shortened the
  link bring-up; not included here.
