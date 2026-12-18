#!/bin/bash -e
# Release info, user groups, loot directory, cleanup.

R="${ROOTFS_DIR}"

install -d -m 755 "${R}/etc/zerosec"
cat > "${R}/etc/zerosec/release" <<RELEASE
ZeroSec $(date +%Y.%m.%d) (git ${ZS_GIT:-unknown})
base: Raspberry Pi OS ${RELEASE} armhf, built with pi-gen $(git -C "${BASE_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)
RELEASE
chmod 644 "${R}/etc/zerosec/release"

on_chroot << CHROOT
set -e
# Packet capture without root (dumpcap is setuid to the wireshark group),
# Kismet capture helpers, and NetworkManager control.
for grp in wireshark kismet netdev; do
	if getent group "\$grp" >/dev/null; then
		adduser "${ZS_USER}" "\$grp"
	fi
done
install -d -m 750 -o "${ZS_USER}" -g "${ZS_USER}" "/home/${ZS_USER}/loot"

# Optional tools that start daemons on install: off until asked for.
for unit in arpwatch.service kismet.service; do
	systemctl disable "\$unit" 2>/dev/null || true
done

apt-get clean
CHROOT
