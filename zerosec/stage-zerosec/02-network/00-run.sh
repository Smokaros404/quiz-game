#!/bin/bash -e
# ZeroSec networking: USB Ethernet gadget, zerosec.txt provisioning,
# setup hotspot, NetworkManager privacy defaults.

R="${ROOTFS_DIR}"

install -m 755 files/zerosec-apply-settings "${R}/usr/local/sbin/zerosec-apply-settings"
install -m 755 files/zerosec-setup-ap "${R}/usr/local/sbin/zerosec-setup-ap"
install -m 644 files/zerosec-settings.service "${R}/etc/systemd/system/zerosec-settings.service"
install -m 644 files/zerosec-setup-ap.service "${R}/etc/systemd/system/zerosec-setup-ap.service"
install -m 644 files/NetworkManager-zerosec.conf "${R}/etc/NetworkManager/conf.d/90-zerosec.conf"
install -d -m 755 "${R}/usr/share/zerosec"
install -m 644 files/zerosec.txt "${R}/usr/share/zerosec/zerosec.txt"
install -d -m 700 "${R}/etc/zerosec"

# zerosec.txt on the boot partition, pre-filled from build.conf. It is
# applied and blanked at first boot.
BOOTCONF="${R}/boot/firmware/zerosec.txt"
cp files/zerosec.txt "$BOOTCONF"
setval() {
	# Replace "KEY=" with "KEY=value". Done in awk, which takes the value
	# from the environment, so any character in a password is safe.
	[ -n "$2" ] || return 0
	ZS_K="$1" ZS_V="$2" awk '
		BEGIN { k = ENVIRON["ZS_K"]; v = ENVIRON["ZS_V"] }
		$0 == k "=" { print k "=" v; next }
		{ print }' "$BOOTCONF" > "${BOOTCONF}.tmp"
	mv "${BOOTCONF}.tmp" "$BOOTCONF"
}
setval WIFI_COUNTRY "${ZS_WIFI_COUNTRY}"
setval WIFI_SSID "${ZS_WIFI_SSID}"
setval WIFI_PSK "${ZS_WIFI_PSK}"
setval AP_PSK "${ZS_AP_PSK}"
chmod 644 "$BOOTCONF"

# USB Ethernet gadget from Raspberry Pi's own rpi-usb-gadget package: one
# micro-USB cable gives the host a network link to the Pi at 10.12.194.1.
# "rpi-usb-gadget on" refuses to run in the build chroot (it checks the
# device-tree model of the build host), so do what it does here; its boot-
# time "start" creates the NetworkManager profiles on first boot.
GADGET="${R}/usr/bin/rpi-usb-gadget"
gadget_ok=1
[ -x "$GADGET" ] && grep -q '/etc/modules-load.d/usb-gadget.conf' "$GADGET" || gadget_ok=0
[ -f "${R}/usr/lib/systemd/system/rpi-usb-gadget.service" ] || [ -f "${R}/lib/systemd/system/rpi-usb-gadget.service" ] || gadget_ok=0
if [ "$gadget_ok" != 1 ]; then
	echo "rpi-usb-gadget is missing or has changed: check stage-zerosec/02-network/00-run.sh" >&2
	exit 1
fi
printf 'libcomposite\n' > "${R}/etc/modules-load.d/usb-gadget.conf"
CFG="${R}/boot/firmware/config.txt"
# The exact line rpi-usb-gadget looks for. (Stock config.txt already has a
# "dtoverlay=dwc2,dr_mode=host" under [cm5]: that one doesn't count.)
OVERLAY='dtoverlay=dwc2,dr_mode=peripheral'
if ! grep -qx "$OVERLAY" "$CFG"; then
	[ -z "$(tail -c1 "$CFG")" ] || echo >> "$CFG"
	[ "$(grep -E '^[[:space:]]*\[[^]]*\]' "$CFG" | tail -n1 | tr -d '[:space:]')" = "[all]" ] || printf '\n[all]\n' >> "$CFG"
	echo "$OVERLAY" >> "$CFG"
fi
# The last filter section must be [all], or the overlay won't apply to a Pi Zero W.
[ "$(grep -E '^[[:space:]]*\[[^]]*\]' "$CFG" | tail -n1 | tr -d '[:space:]')" = "[all]" ] || { echo "config.txt: dwc2 overlay is not under [all]" >&2; exit 1; }

on_chroot << 'CHROOT'
set -e
systemctl enable zerosec-settings.service
# Starts only once /etc/zerosec/ap.psk exists (ConditionPathExists).
systemctl enable zerosec-setup-ap.service
systemctl enable rpi-usb-gadget.service rpi-usb-gadget-ics.service
CHROOT
