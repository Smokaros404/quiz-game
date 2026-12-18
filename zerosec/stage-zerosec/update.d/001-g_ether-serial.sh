#!/bin/bash
# Images built with rpi-usb-gadget 1.0.x got an empty iSerialNumber= in the
# g_ether options (the build read the build host's /proc/cpuinfo). On the
# Pi, put the board's real serial there, as the package intends.
set -euo pipefail
CONF=/usr/lib/modprobe.d/g_ether.conf
[ -f "$CONF" ] || exit 0
SERIAL="$(awk '/^Serial/ {print $3}' /proc/cpuinfo)"
[[ "$SERIAL" =~ ^[0-9a-fA-F]+$ ]] || exit 0
if grep -qE 'iSerialNumber=[0-9a-fA-F]+([[:space:]]|$)' "$CONF"; then
	exit 0
fi
sed -i -E 's/[[:space:]]+iSerialNumber=[^[:space:]]*//' "$CONF"
sed -i -E "s/^(options g_ether .*)\$/\\1 iSerialNumber=${SERIAL}/" "$CONF"
echo "g_ether serial set; it applies after a reboot"
