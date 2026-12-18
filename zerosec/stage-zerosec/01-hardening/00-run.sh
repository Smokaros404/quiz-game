#!/bin/bash -e
# ZeroSec hardening: SSH, kernel, firewall, fail2ban, updates, boot config.

R="${ROOTFS_DIR}"

install -m 644 files/sshd-zerosec.conf "${R}/etc/ssh/sshd_config.d/10-zerosec.conf"
if [ "${ZS_SSH_KEY_ONLY}" = "1" ]; then
	printf '# Set at build time: keys only\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n' \
		> "${R}/etc/ssh/sshd_config.d/05-zerosec-auth.conf"
	chmod 644 "${R}/etc/ssh/sshd_config.d/05-zerosec-auth.conf"
fi
install -m 644 files/issue.net "${R}/etc/issue.net"
install -m 644 files/motd "${R}/etc/motd"

install -m 644 files/sysctl-zerosec.conf "${R}/etc/sysctl.d/90-zerosec.conf"
install -m 644 files/modprobe-zerosec.conf "${R}/etc/modprobe.d/zerosec-blacklist.conf"
install -m 755 files/nftables.conf "${R}/etc/nftables.conf"
install -m 644 files/fail2ban-zerosec.local "${R}/etc/fail2ban/jail.d/zerosec.local"
install -d -m 755 "${R}/etc/systemd/journald.conf.d"
install -m 644 files/journald-zerosec.conf "${R}/etc/systemd/journald.conf.d/zerosec.conf"

if [ "${ZS_AUTO_UPDATES}" = "1" ]; then
	install -m 644 files/20auto-upgrades "${R}/etc/apt/apt.conf.d/20auto-upgrades"
	install -m 644 files/52zerosec-unattended-upgrades "${R}/etc/apt/apt.conf.d/52zerosec-unattended-upgrades"
fi

# --- Boot configuration: headless, low memory, status LED, serial console
CFG="${R}/boot/firmware/config.txt"
sed -i \
	-e 's/^dtparam=audio=on/dtparam=audio=off/' \
	-e 's/^camera_auto_detect=1/camera_auto_detect=0/' \
	-e 's/^display_auto_detect=1/display_auto_detect=0/' \
	-e 's/^dtoverlay=vc4-kms-v3d/#dtoverlay=vc4-kms-v3d/' \
	-e 's/^max_framebuffers=2/#max_framebuffers=2/' \
	"$CFG"
# Terminate the last line, then add ours under an [all] filter (once).
if grep -qx '# --- ZeroSec (headless) ---' "$CFG"; then
	sed -i '/^# --- ZeroSec (headless) ---$/,$d' "$CFG"
fi
[ -z "$(tail -c1 "$CFG")" ] || echo >> "$CFG"
if [ "$(grep -E '^[[:space:]]*\[[^]]*\]' "$CFG" | tail -n1 | tr -d '[:space:]')" != "[all]" ]; then
	printf '\n[all]\n' >> "$CFG"
fi
{
	echo "# --- ZeroSec (headless) ---"
	echo "# Less RAM for the GPU: nothing is drawn on a screen."
	echo "gpu_mem=32"
	echo "# Heartbeat on the green LED once the kernel is up."
	echo "dtparam=act_led_trigger=heartbeat"
	echo "# Serial console on GPIO14/15 (pins 8/10), 115200 baud, for rescue."
	echo "enable_uart=1"
	if [ "${ZS_DISABLE_BLUETOOTH}" = "1" ]; then
		echo "dtoverlay=disable-bt"
	fi
} >> "$CFG"

on_chroot << EOF
set -e
systemctl enable nftables.service fail2ban.service ssh.service

# Raspberry Pi Connect relays shell access through a cloud service: not on
# a security appliance.
if dpkg -s rpi-connect-lite >/dev/null 2>&1; then
	apt-get purge -y rpi-connect-lite
fi

if [ "${ZS_DISABLE_BLUETOOTH}" = "1" ]; then
	systemctl disable bluetooth.service 2>/dev/null || true
	systemctl mask hciuart.service
fi

# Services a headless sensor doesn't need
for unit in triggerhappy.service triggerhappy.socket cups.service cups-browsed.service; do
	systemctl disable "\$unit" 2>/dev/null || true
done

if [ "${ZS_AUTO_UPDATES}" = "1" ]; then
	systemctl enable unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer
fi

# Fail the build now rather than lock the user out at first boot.
mkdir -p /run/sshd
ssh-keygen -q -t ed25519 -N '' -f /var/tmp/zerosec-test-hostkey
/usr/sbin/sshd -t -h /var/tmp/zerosec-test-hostkey
rm -f /var/tmp/zerosec-test-hostkey /var/tmp/zerosec-test-hostkey.pub
EOF
