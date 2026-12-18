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

# USB Ethernet gadget, from Raspberry Pi's rpi-usb-gadget package: one
# micro-USB cable gives the host a network link to the Pi at 10.12.194.1.
# "rpi-usb-gadget on" can't run in the build chroot (it checks the build
# host's device-tree model, and older versions need a running
# NetworkManager), so do what it does here. Two package generations exist:
#   1.1.0+  libcomposite gadget built by rpi-usb-gadget.service, which also
#           writes its NetworkManager profiles at first boot
#   1.0.x   g_ether module; profiles must exist before boot
GADGET="${R}/usr/bin/rpi-usb-gadget"
if [ ! -x "$GADGET" ]; then
	echo "rpi-usb-gadget is not installed (stage2 should install it): no USB networking" >&2
	exit 1
fi
GADGET_VER="$(on_chroot <<< "dpkg-query -W -f='\${Version}' rpi-usb-gadget" | tail -n1)"
if [ -f "${R}/usr/lib/systemd/system/rpi-usb-gadget.service" ] || [ -f "${R}/lib/systemd/system/rpi-usb-gadget.service" ]; then
	GADGET_GEN=composite
	GADGET_MODULE=libcomposite
else
	GADGET_GEN=g_ether
	GADGET_MODULE=g_ether
fi
log "rpi-usb-gadget ${GADGET_VER}: ${GADGET_GEN} gadget"

printf '%s\n' "$GADGET_MODULE" > "${R}/etc/modules-load.d/usb-gadget.conf"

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

# udev marks USB gadget netdevs unmanaged; NetworkManager must manage usb0.
cat > "${R}/etc/NetworkManager/conf.d/91-zerosec-usb-gadget.conf" << 'NMCONF'
# ZeroSec: let NetworkManager manage the USB gadget link
[device-zerosec-usb-gadget]
match-device=interface-name:usb0
managed=1
NMCONF

if [ "$GADGET_GEN" = g_ether ]; then
	# The two profiles rpi-usb-gadget 1.0.x creates (same names, so its
	# ICS watcher and "rpi-usb-gadget status|off" keep working), written
	# offline. A later upgrade to 1.1.0+ replaces them with its own.
	install -d -m 755 "${R}/etc/NetworkManager/dnsmasq-shared.d"
	cat > "${R}/etc/NetworkManager/dnsmasq-shared.d/90-rpi-usb-gadget-lease.conf" << 'DNSMASQ'
# Written by ZeroSec, as rpi-usb-gadget does
dhcp-authoritative
dhcp-option=51,120
quiet-dhcp
DNSMASQ
	on_chroot << 'CHROOT'
set -e
D=/etc/NetworkManager/system-connections
mkdir -p "$D"
nmcli --offline connection add type ethernet ifname usb0 con-name 'USB Gadget (shared)' \
	connection.autoconnect yes connection.autoconnect-priority 10 \
	ipv4.method shared ipv4.addresses 10.12.194.1/28 \
	ipv6.method disabled > "$D/USB Gadget (shared).nmconnection"
nmcli --offline connection add type ethernet ifname usb0 con-name 'USB Gadget (client)' \
	connection.autoconnect no connection.autoconnect-priority 100 \
	ipv4.method auto ipv4.may-fail yes ipv4.route-metric 100 ipv4.dhcp-timeout 6 \
	ipv6.method disabled > "$D/USB Gadget (client).nmconnection"
chmod 600 "$D/USB Gadget (shared).nmconnection" "$D/USB Gadget (client).nmconnection"
CHROOT
	# 1.0.x stamps the board serial into the g_ether options when it is
	# installed, reading /proc/cpuinfo, which in the build chroot is the
	# build host's: the option is left empty. Drop it; g_ether then works
	# without one (update.d/001 stamps the real serial on a running Pi).
	G_CONF="${R}/usr/lib/modprobe.d/g_ether.conf"
	if [ -f "$G_CONF" ]; then
		sed -i -E 's/[[:space:]]+iSerialNumber=([^[:space:]]*<serial>[^[:space:]]*|)([[:space:]]|$)/\2/' "$G_CONF"
		log "g_ether options: $(cat "$G_CONF")"
	fi
	GADGET_UNITS="rpi-usb-gadget-ics.service"
else
	GADGET_UNITS="rpi-usb-gadget.service rpi-usb-gadget-ics.service"
fi

on_chroot << CHROOT
set -e
systemctl enable zerosec-settings.service
# Starts only once /etc/zerosec/ap.psk exists (ConditionPathExists).
systemctl enable zerosec-setup-ap.service
systemctl enable ${GADGET_UNITS}
CHROOT
