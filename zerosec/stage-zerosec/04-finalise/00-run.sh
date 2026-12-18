#!/bin/bash -e
# Release info, user groups, loot directory, cleanup.

R="${ROOTFS_DIR}"

install -d -m 755 "${R}/etc/zerosec"
cat > "${R}/etc/zerosec/release" <<RELEASE
ZeroSec $(date +%Y.%m.%d) (git ${ZS_GIT:-unknown})
base: Raspberry Pi OS ${RELEASE} armhf, built with pi-gen $(git -C "${BASE_DIR}" rev-parse --short HEAD 2>/dev/null || echo unknown)
RELEASE
chmod 644 "${R}/etc/zerosec/release"

# State for "zerosec self-update": where updates come from, which commit
# this image was built from, and the package lists it was built with.
{
	echo "# Where 'zerosec self-update' downloads ZeroSec from (https only)."
	printf 'ZS_UPDATE_REPO="%s"\n' "${ZS_UPDATE_REPO}"
	printf 'ZS_UPDATE_REF="%s"\n' "${ZS_UPDATE_REF}"
	printf 'ZS_UPDATE_SUBDIR="%s"\n' "${ZS_UPDATE_SUBDIR}"
} > "${R}/etc/zerosec/update.conf"
printf '%s\n' "${ZS_GIT_FULL}" > "${R}/etc/zerosec/installed-commit"
grep -Ev '^[[:space:]]*(#|$)' ../00-tools/00-packages | tr -s ' \t' '\n' | grep . > "${R}/etc/zerosec/packages.list"
grep -Ev '^[[:space:]]*(#|$)' ../00-tools/files/tools-optional.list | awk '{print $1}' > "${R}/etc/zerosec/tools-optional.list"
# One-time update steps already reflected in this image
: > "${R}/etc/zerosec/update-steps.done"
for step in ../update.d/[0-9]*.sh; do
	[ -f "$step" ] && basename "$step" >> "${R}/etc/zerosec/update-steps.done"
done
chmod 644 "${R}"/etc/zerosec/{update.conf,installed-commit,packages.list,tools-optional.list,update-steps.done}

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
