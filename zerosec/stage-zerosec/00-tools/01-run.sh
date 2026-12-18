#!/bin/bash -e
# Install the optional tool list one package at a time, so one missing
# package does not fail the whole build.

mkdir -p "${ROOTFS_DIR}/etc/zerosec"
: > "${ROOTFS_DIR}/etc/zerosec/skipped-packages.txt"

if [ "${ZS_OPTIONAL_TOOLS:-1}" != "1" ]; then
	log "ZS_OPTIONAL_TOOLS=0: skipping optional tools"
	exit 0
fi

# /tmp is a fresh tmpfs inside on_chroot, so stage the list in /var/tmp.
grep -Ev '^[[:space:]]*(#|$)' files/tools-optional.list | awk '{print $1}' \
	> "${ROOTFS_DIR}/var/tmp/zerosec-tools.list"

on_chroot << 'CHROOT'
export DEBIAN_FRONTEND=noninteractive
while read -r pkg; do
	if apt-get install -y --no-install-recommends "$pkg" </dev/null; then
		echo "zerosec: installed $pkg"
	else
		echo "zerosec: SKIPPED $pkg"
		echo "$pkg" >> /etc/zerosec/skipped-packages.txt
	fi
done < /var/tmp/zerosec-tools.list
rm -f /var/tmp/zerosec-tools.list
apt-get clean
CHROOT
