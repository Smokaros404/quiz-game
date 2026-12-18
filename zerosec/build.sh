#!/usr/bin/env bash
# Build the ZeroSec image for the Raspberry Pi Zero W with pi-gen.
#
#   ./build.sh                 build in Docker (recommended)
#   ./build.sh --native        build directly on a Debian/Ubuntu host (runs sudo)
#   ./build.sh --resume        retry after a failure in ZeroSec's own stage,
#                              reusing the finished base system (saves ~45 min)
#   ./build.sh --continue      resume a failed Docker build from the start
#   ./build.sh --clean         remove a leftover pi-gen container, then build
#   ./build.sh --prepare-only  set up .build/pi-gen and its config, don't build
#   ./build.sh -c other.conf   use another config file
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="${HERE}/build.conf"
MODE=docker
CONTINUE=0
RESUME=0
CLEAN_CONTAINER=0

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m==>\033[0m %s\n' "$*"; }

while [ $# -gt 0 ]; do
	case "$1" in
		--native) MODE=native ;;
		--continue) CONTINUE=1 ;;
		--resume) CONTINUE=1; RESUME=1 ;;
		--clean) CLEAN_CONTAINER=1 ;;
		--prepare-only) MODE=prepare ;;
		-c) shift; CONF="$(realpath "${1:?-c needs a file}")" ;;
		-h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*) die "unknown option: $1 (see --help)" ;;
	esac
	shift
done

[ -f "$CONF" ] || die "no config at $CONF. Run: cp build.conf.example build.conf && \$EDITOR build.conf"
# shellcheck source=build.conf.example
source "$CONF"

# ---------------------------------------------------------------- defaults
ZS_USER="${ZS_USER:-zsadmin}"
ZS_PASSWORD="${ZS_PASSWORD:-}"
ZS_SSH_PUBKEY="${ZS_SSH_PUBKEY:-}"
ZS_SSH_PUBKEY_FILE="${ZS_SSH_PUBKEY_FILE:-}"
ZS_SSH_KEY_ONLY="${ZS_SSH_KEY_ONLY:-1}"
ZS_HOSTNAME="${ZS_HOSTNAME:-zerosec}"
ZS_TIMEZONE="${ZS_TIMEZONE:-Etc/UTC}"
ZS_LOCALE="${ZS_LOCALE:-en_US.UTF-8}"
ZS_KEYMAP="${ZS_KEYMAP:-us}"
ZS_KEYBOARD_LAYOUT="${ZS_KEYBOARD_LAYOUT:-English (US)}"
ZS_WIFI_COUNTRY="${ZS_WIFI_COUNTRY:-}"
ZS_WIFI_SSID="${ZS_WIFI_SSID:-}"
ZS_WIFI_PSK="${ZS_WIFI_PSK:-}"
ZS_AP_PSK="${ZS_AP_PSK:-}"
ZS_OPTIONAL_TOOLS="${ZS_OPTIONAL_TOOLS:-1}"
ZS_DISABLE_BLUETOOTH="${ZS_DISABLE_BLUETOOTH:-1}"
ZS_AUTO_UPDATES="${ZS_AUTO_UPDATES:-1}"
PIGEN_REPO="${PIGEN_REPO:-https://github.com/RPi-Distro/pi-gen.git}"
PIGEN_REF="${PIGEN_REF:-master}"
RELEASE="${RELEASE:-trixie}"

# ---------------------------------------------------------------- validation
[[ "$ZS_USER" =~ ^[a-z][-a-z0-9_]{0,31}$ ]] || die "ZS_USER must be lowercase letters, digits, - or _"
case "$ZS_USER" in root|pi|daemon|bin|sys|nobody) die "pick a different ZS_USER than '$ZS_USER'" ;; esac
[[ "$ZS_HOSTNAME" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || die "ZS_HOSTNAME must be a lowercase DNS label"
[ -z "$ZS_WIFI_COUNTRY" ] || [[ "$ZS_WIFI_COUNTRY" =~ ^[A-Z]{2}$ ]] || die "ZS_WIFI_COUNTRY must be two capital letters, e.g. US"
if [ -n "$ZS_WIFI_SSID" ]; then
	[ -n "$ZS_WIFI_COUNTRY" ] || die "ZS_WIFI_SSID needs ZS_WIFI_COUNTRY (Wi-Fi stays blocked without it)"
	[ ${#ZS_WIFI_SSID} -le 32 ] || die "ZS_WIFI_SSID is longer than 32 bytes"
fi
if [ -n "$ZS_WIFI_PSK" ] && ! { [ ${#ZS_WIFI_PSK} -ge 8 ] && [ ${#ZS_WIFI_PSK} -le 63 ]; } \
	&& ! [[ "$ZS_WIFI_PSK" =~ ^[0-9a-fA-F]{64}$ ]]; then
	die "ZS_WIFI_PSK must be 8-63 characters (or 64 hex digits)"
fi
if [ -n "$ZS_AP_PSK" ]; then
	{ [ ${#ZS_AP_PSK} -ge 8 ] && [ ${#ZS_AP_PSK} -le 63 ]; } || die "ZS_AP_PSK must be 8-63 characters"
	[ -n "$ZS_WIFI_COUNTRY" ] || die "ZS_AP_PSK needs ZS_WIFI_COUNTRY"
fi
case "$PIGEN_REF" in *arm64*) die "PIGEN_REF '$PIGEN_REF' is 64-bit; the Pi Zero W (ARMv6) needs the armhf 'master' branch" ;; esac

if [ -n "$ZS_SSH_PUBKEY_FILE" ]; then
	[ -f "$ZS_SSH_PUBKEY_FILE" ] || die "ZS_SSH_PUBKEY_FILE not found: $ZS_SSH_PUBKEY_FILE"
	ZS_SSH_PUBKEY="$(grep -v '^[[:space:]]*#' "$ZS_SSH_PUBKEY_FILE" | grep -m1 .)"
fi
if [ -n "$ZS_SSH_PUBKEY" ]; then
	[[ "$ZS_SSH_PUBKEY" =~ ^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)\ [A-Za-z0-9+/=]+ ]] \
		|| die "ZS_SSH_PUBKEY doesn't look like an OpenSSH public key"
	if command -v ssh-keygen >/dev/null; then
		ssh-keygen -l -f <(printf '%s\n' "$ZS_SSH_PUBKEY") >/dev/null 2>&1 || die "ssh-keygen rejects ZS_SSH_PUBKEY"
	fi
elif [ "$ZS_SSH_KEY_ONLY" = 1 ]; then
	die "ZS_SSH_KEY_ONLY=1 needs ZS_SSH_PUBKEY or ZS_SSH_PUBKEY_FILE (or set ZS_SSH_KEY_ONLY=0)"
fi

mkdir -p "${HERE}/deploy"
CRED="${HERE}/deploy/credentials.txt"
# Keep the generated password across rebuilds: a resumed build reuses a
# user created with it, and the password you already know keeps working.
if [ -z "$ZS_PASSWORD" ] && [ -f "$CRED" ] && [ "$(sed -n 's/^user: //p' "$CRED")" = "$ZS_USER" ]; then
	ZS_PASSWORD="$(sed -n 's/^password: //p' "$CRED")"
	info "reusing the password in deploy/credentials.txt"
fi
if [ -z "$ZS_PASSWORD" ]; then
	# "|| true": head exits after 20 bytes, so tr dies of SIGPIPE, which
	# pipefail + set -e would turn into a silent exit.
	ZS_PASSWORD="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 20 || true)"
	umask 077
	printf 'user: %s\npassword: %s\n' "$ZS_USER" "$ZS_PASSWORD" >"${HERE}/deploy/credentials.txt"
	umask 022
	info "generated a password for ${ZS_USER}: saved to deploy/credentials.txt"
fi
[ ${#ZS_PASSWORD} -ge 8 ] || die "ZS_PASSWORD must be at least 8 characters"

# ---------------------------------------------------------------- pi-gen tree
PIGEN="${HERE}/.build/pi-gen"
if [ -d "${PIGEN}/.git" ]; then
	info "updating pi-gen (${PIGEN_REF})"
	git -C "$PIGEN" fetch -q --depth 1 origin "$PIGEN_REF"
	git -C "$PIGEN" checkout -q --force FETCH_HEAD
	git -C "$PIGEN" clean -qfdx -e work -e deploy
else
	info "cloning pi-gen (${PIGEN_REF})"
	mkdir -p "${HERE}/.build"
	git clone -q --depth 1 --branch "$PIGEN_REF" "$PIGEN_REPO" "$PIGEN"
fi
grep -q '^export ARCH=armhf' "${PIGEN}/build.sh" || die "this pi-gen checkout does not build armhf; the Pi Zero W needs armhf"

rm -rf "${PIGEN}/stage-zerosec"
cp -a "${HERE}/stage-zerosec" "${PIGEN}/stage-zerosec"
# Only export the ZeroSec image, not the plain Lite image from stage2.
touch "${PIGEN}/stage2/SKIP_IMAGES"
if [ "$RESUME" = 1 ]; then
	# The base system from the failed run is still in the build volume.
	touch "${PIGEN}/stage0/SKIP" "${PIGEN}/stage1/SKIP" "${PIGEN}/stage2/SKIP"
	info "resuming: reusing the finished base system (stages 0-2)"
fi

ZS_GIT="$(git -C "$HERE" rev-parse --short HEAD 2>/dev/null || echo unknown)"
ZS_GIT_FULL="$(git -C "$HERE" rev-parse HEAD 2>/dev/null || echo unknown)"

# Where "zerosec self-update" on the Pi downloads updates from: by default
# the repository and branch this checkout came from.
if [ -z "${ZS_UPDATE_REPO:-}" ]; then
	ZS_UPDATE_REPO="$(git -C "$HERE" remote get-url origin 2>/dev/null || true)"
	case "$ZS_UPDATE_REPO" in
		git@github.com:*) ZS_UPDATE_REPO="https://github.com/${ZS_UPDATE_REPO#git@github.com:}" ;;
		ssh://git@github.com/*) ZS_UPDATE_REPO="https://github.com/${ZS_UPDATE_REPO#ssh://git@github.com/}" ;;
	esac
	case "$ZS_UPDATE_REPO" in
		https://github.com/*) ;;
		*) ZS_UPDATE_REPO="" ;;   # local or unknown origin: no self-update
	esac
fi
ZS_UPDATE_REF="${ZS_UPDATE_REF:-$(git -C "$HERE" symbolic-ref --short HEAD 2>/dev/null || echo main)}"
ZS_UPDATE_SUBDIR="${ZS_UPDATE_SUBDIR-$(git -C "$HERE" rev-parse --show-prefix 2>/dev/null | sed 's|/$||')}"
[ -n "$ZS_UPDATE_REPO" ] || info "no GitHub origin found: 'zerosec self-update' will need ZS_UPDATE_REPO in /etc/zerosec/update.conf"

{
	echo "# Generated by zerosec/build.sh: edit build.conf instead."
	q() { printf 'export %s=%q\n' "$1" "$2"; }
	q IMG_NAME "zerosec"
	q RELEASE "$RELEASE"
	q PI_GEN_RELEASE "ZeroSec for Raspberry Pi Zero W"
	q TARGET_HOSTNAME "$ZS_HOSTNAME"
	q FIRST_USER_NAME "$ZS_USER"
	q FIRST_USER_PASS "$ZS_PASSWORD"
	q DISABLE_FIRST_BOOT_USER_RENAME 1
	q ENABLE_SSH 1
	q PUBKEY_SSH_FIRST_USER "$ZS_SSH_PUBKEY"
	q PUBKEY_ONLY_SSH "$( [ -n "$ZS_SSH_PUBKEY" ] && [ "$ZS_SSH_KEY_ONLY" = 1 ] && echo 1 || echo 0 )"
	q LOCALE_DEFAULT "$ZS_LOCALE"
	q KEYBOARD_KEYMAP "$ZS_KEYMAP"
	q KEYBOARD_LAYOUT "$ZS_KEYBOARD_LAYOUT"
	q TIMEZONE_DEFAULT "$ZS_TIMEZONE"
	[ -z "$ZS_WIFI_COUNTRY" ] || q WPA_COUNTRY "$ZS_WIFI_COUNTRY"
	q ENABLE_CLOUD_INIT 0
	q STAGE_LIST "stage0 stage1 stage2 stage-zerosec"
	q DEPLOY_COMPRESSION "xz"
	q ZS_USER "$ZS_USER"
	q ZS_SSH_KEY_ONLY "$( [ -n "$ZS_SSH_PUBKEY" ] && [ "$ZS_SSH_KEY_ONLY" = 1 ] && echo 1 || echo 0 )"
	q ZS_WIFI_COUNTRY "$ZS_WIFI_COUNTRY"
	q ZS_WIFI_SSID "$ZS_WIFI_SSID"
	q ZS_WIFI_PSK "$ZS_WIFI_PSK"
	q ZS_AP_PSK "$ZS_AP_PSK"
	q ZS_OPTIONAL_TOOLS "$ZS_OPTIONAL_TOOLS"
	q ZS_DISABLE_BLUETOOTH "$ZS_DISABLE_BLUETOOTH"
	q ZS_AUTO_UPDATES "$ZS_AUTO_UPDATES"
	q ZS_GIT "$ZS_GIT"
	q ZS_GIT_FULL "$ZS_GIT_FULL"
	q ZS_UPDATE_REPO "$ZS_UPDATE_REPO"
	q ZS_UPDATE_REF "$ZS_UPDATE_REF"
	q ZS_UPDATE_SUBDIR "$ZS_UPDATE_SUBDIR"
} >"${PIGEN}/config"
chmod 600 "${PIGEN}/config"

# ---------------------------------------------------------------- build
cd "$PIGEN"
if [ "$MODE" = prepare ]; then
	info "prepared ${PIGEN} (config + stage-zerosec); not building"
	exit 0
fi
if [ "$MODE" = docker ]; then
	command -v docker >/dev/null || die "docker not found (install Docker, or use --native on Debian/Ubuntu)"
	DOCKER=docker
	docker ps >/dev/null 2>&1 || DOCKER="sudo docker"
	if [ -n "$($DOCKER ps -a --filter name='^pigen_work$' -q)" ]; then
		if [ "$CLEAN_CONTAINER" = 1 ]; then
			info "removing the old pigen_work container"
			$DOCKER rm -v pigen_work >/dev/null
		elif [ "$CONTINUE" != 1 ]; then
			die "a previous build container (pigen_work) exists: rerun with --resume (or --continue) to reuse it, or --clean to start over"
		fi
	elif [ "$RESUME" = 1 ]; then
		die "--resume needs the container of a failed build (pigen_work), and there is none: run ./build.sh"
	fi
	info "building in Docker: this takes 1-3 hours, mostly emulating ARM"
	DOCKER="$DOCKER" CONTINUE="$CONTINUE" PRESERVE_CONTAINER=0 ./build-docker.sh
else
	info "building natively (needs root and pi-gen's host dependencies: see pi-gen/README.md)"
	sudo CLEAN=1 ./build.sh
fi

info "copying images to ${HERE}/deploy"
mkdir -p "${HERE}/deploy"
find "${PIGEN}/deploy" -maxdepth 1 -type f \( -name '*.img*' -o -name '*.info' -o -name '*.bmap' -o -name '*.log' \) \
	-exec cp -f {} "${HERE}/deploy/" \;
ls -lh "${HERE}/deploy"
[ ! -f "${HERE}/deploy/credentials.txt" ] || info "login: $(sed -n 1p "${HERE}/deploy/credentials.txt") / see deploy/credentials.txt"
info "done. Flash deploy/*-zerosec-pizerow.img.xz with Raspberry Pi Imager ('Use custom', no OS customisation) or:"
echo "    xzcat deploy/*-zerosec-pizerow.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress"
