# ZeroSec: a security OS for the Raspberry Pi Zero W (headless)

ZeroSec is a custom Raspberry Pi OS Lite image for the **Raspberry Pi Zero W**,
built with [pi-gen](https://github.com/RPi-Distro/pi-gen), Raspberry Pi's own
image builder. You get a small, hardened Linux box that you never connect a
screen or keyboard to. You reach it over one USB cable, over Wi-Fi, or over its
own setup hotspot, and it carries a network-security toolkit for auditing
networks you're allowed to test.

> **Use it lawfully.** Scan, capture or attack only networks and systems you
> own or have written permission to test. Wi-Fi capture and MITM tools are
> illegal to use against other people's networks in most countries.

## What you get

| Area | Details |
|---|---|
| Base | Raspberry Pi OS Lite, 32-bit (armhf, required for the Zero W's ARMv6 CPU), Debian 13 "trixie" |
| Headless access | **USB Ethernet gadget**: one micro-USB cable to a laptop gives a network link (Windows, macOS, Linux, no drivers needed); **Wi-Fi** set from a text file on the SD card; **setup hotspot** if Wi-Fi fails; **serial console** on the GPIO pins; `<hostname>.local` via mDNS |
| Hardening | nftables firewall (default-deny inbound), SSH with keys only, root login disabled, per-source SSH rate limit, fail2ban, kernel and network sysctls, unused protocols and filesystems blacklisted, daily automatic updates, Raspberry Pi Connect (cloud remote access) removed, Bluetooth off, random MAC addresses on Wi-Fi |
| Tools (core) | nmap, ncat, tcpdump, tshark, arp-scan, netdiscover, hping3, aircrack-ng, iw, macchanger, scapy, socat, mtr, iperf3, Lynis |
| Tools (optional) | masscan, bettercap, ettercap, dsniff, wifite, reaver, bully, hcxdumptool/hcxtools, kismet, impacket, smbclient, sslscan, testssl.sh, nikto, sqlmap, gobuster, ffuf, hydra, john, arpwatch, rkhunter, chkrootkit and more ([full list](stage-zerosec/00-tools/files/tools-optional.list)) |
| `zerosec` CLI | status, firewall, Wi-Fi, hotspot, USB role, MAC, monitor mode, scans and captures into `~/loot`, ARP-watch sensor, Lynis audit, updates |

## 1. Build the image

You need a **Linux** machine (or a Linux VM / WSL2) with **Docker**, about
**15 GB** of free disk, and 1–3 hours: most of the time goes on emulating the
ARM CPU.

```bash
cd zerosec
cp build.conf.example build.conf
nano build.conf          # at least: ZS_SSH_PUBKEY_FILE and ZS_WIFI_COUNTRY
./build.sh
```

Settings in `build.conf`:

| Setting | Default | Meaning |
|---|---|---|
| `ZS_USER` | `zsadmin` | Login user |
| `ZS_PASSWORD` | random | Password (for sudo). Left empty, a random one is generated and saved to `deploy/credentials.txt` |
| `ZS_SSH_PUBKEY` / `ZS_SSH_PUBKEY_FILE` | | Your SSH public key, e.g. `~/.ssh/id_ed25519.pub` |
| `ZS_SSH_KEY_ONLY` | `1` | Refuse SSH password logins (needs a key) |
| `ZS_HOSTNAME` | `zerosec` | Reach the Pi as `zerosec.local` |
| `ZS_WIFI_COUNTRY` | | Two-letter code (US, GB, DE, GR…). Wi-Fi stays blocked until it's set |
| `ZS_WIFI_SSID` / `ZS_WIFI_PSK` | | Wi-Fi to join on first boot (optional) |
| `ZS_AP_PSK` | | Password for the fallback setup hotspot (optional) |
| `ZS_OPTIONAL_TOOLS` | `1` | Install the optional tools |
| `ZS_DISABLE_BLUETOOTH` | `1` | Bluetooth off; frees the UART for the serial console |
| `ZS_AUTO_UPDATES` | `1` | Daily unattended upgrades, no automatic reboot |

Other build options: `./build.sh --resume` (after a failure in ZeroSec's own
stage: reuses the finished base system, saving most of the build time),
`--continue` (resume a failed build from the start), `--clean` (discard a
failed build's container), `--native` (no Docker, on a Debian/Ubuntu host with
pi-gen's dependencies), `--prepare-only` (set up `.build/pi-gen` and stop). A
generated password is kept in `deploy/credentials.txt` and reused by later
builds.

The result is `deploy/image_<date>-zerosec-pizerow.img.xz`.

## 2. Flash it

With **Raspberry Pi Imager**: *Choose OS → Use custom* → pick the `.img.xz`.
When Imager asks about OS customisation, choose **No**: ZeroSec uses its own
settings file (below), and Imager's settings would be ignored.

Or from a terminal (check the device name first, `dd` overwrites it):

```bash
xzcat deploy/image_*-zerosec-pizerow.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

### Optional: settings after flashing, `zerosec.txt`

The card's boot partition (the small FAT one any computer can open) holds
**`zerosec.txt`**. Fill it in to set or change Wi-Fi, the hotspot password,
hostname, SSH key or password, without rebuilding the image:

```ini
WIFI_COUNTRY=GB
WIFI_SSID=MyLab
WIFI_PSK=correct horse battery staple
AP_PSK=setup-hotspot-pass
SSH_PUBKEY=ssh-ed25519 AAAAC3Nz... me@laptop
```

At boot the Pi applies it, then **resets the file to its blank template** so
passwords don't stay on the card. The outcome, errors included, is written to
`zerosec-setup.log` next to it. You can do this again any time: put the card
in a computer, edit `zerosec.txt`, boot. Values from `build.conf` are
pre-filled into this file and applied the same way on the first boot.

## 3. Connect

The first boot takes 2–3 minutes (it expands the filesystem and creates SSH
host keys). The green LED blinks a **heartbeat** once Linux is running.

**Over USB (simplest).** Plug a micro-USB *data* cable into the Pi port marked
**USB** (the inner one, not PWR) and into your laptop. The laptop powers the Pi
and sees a new network adapter. Then:

```bash
ssh zsadmin@zerosec.local        # or: ssh zsadmin@10.12.194.1
```

The Pi gives your laptop an address by DHCP (10.12.194.2–14). If your laptop
shares its internet connection over that adapter (Windows ICS, macOS Internet
Sharing, Linux "shared"), the Pi notices and uses it for its own internet
access. This is Raspberry Pi's own
[`rpi-usb-gadget`](https://github.com/raspberrypi/rpi-usb-gadget).

**Windows:** rpi-usb-gadget 1.1.0 and later needs no driver. Older versions
(1.0.x, which the Raspberry Pi archive may still ship; the build log says
which: `grep rpi-usb-gadget deploy/build.log`) show up in Device Manager as an
unknown "Raspberry Pi USB Gadget" or "RNDIS" device until you install
Raspberry Pi's driver from the package's
[`windows` folder](https://github.com/raspberrypi/rpi-usb-gadget/tree/main/windows).
macOS and Linux need nothing. Automatic updates move the Pi to the
driverless version once Raspberry Pi publishes it.

**Over Wi-Fi.** With `WIFI_*` set, `ssh zsadmin@zerosec.local`, or find its
address in your router. The Pi Zero W has 2.4 GHz Wi-Fi only.

**Setup hotspot.** With a hotspot password set and no known Wi-Fi in range
90 seconds after boot, the Pi opens a WPA2 network named `ZeroSec-XXXX`. Join
it and `ssh zsadmin@10.42.0.1`. Add a network with `zerosec wifi add "SSID"`,
then `zerosec ap off`.

**Serial console (rescue).** A 3.3 V USB-to-serial adapter on GPIO14/15
(header pins 8 = TX, 10 = RX, 6 = GND), 115200 baud, gives a login prompt
even with no network at all.

## 4. Use it

```text
$ zerosec
zerosec  Raspberry Pi Zero W Rev 1.1
  uptime 12 minutes, 41.2°C, mem 118/427 MB used, disk 3.1G/14G used (23%)

Network
  usb0       UP       10.12.194.1/28
  wlan0      UP       192.168.1.57/24
  USB link:  laptop reaches this Pi at 10.12.194.1 or zerosec.local

Security
  firewall on   ssh on   fail2ban on   auto-updates on   ip_forward=1
```

| Command | What it does |
|---|---|
| `zerosec` / `zerosec status` | System, network and security overview |
| `zerosec scan 192.168.1.0/24 [discover\|quick\|full]` | nmap host discovery and service scan, saved to `~/loot/scans` |
| `zerosec capture wlan0 600 port 53` | tcpdump for 10 minutes (BPF filter optional) to `~/loot/pcap`, in a ring of 10 × 50 MB files |
| `zerosec fw status\|on\|off` | Host firewall |
| `zerosec fw open 4444` / `close 4444` | Open a port until reboot (listeners, reverse shells) |
| `zerosec fw trust tun0` | Treat an interface (e.g. a VPN) as a management link |
| `zerosec wifi list\|saved\|add SSID\|forget NAME` | Wi-Fi client networks |
| `zerosec ap status\|on\|off\|password\|disable` | Setup hotspot |
| `zerosec mac wlan1 random\|vendor\|reset` | Change a MAC address |
| `zerosec monitor wlan1 start\|stop` | Monitor mode on a capable adapter |
| `zerosec usb gadget\|host` | Data port: network link to a laptop, or host for USB devices (reboot) |
| `zerosec sensor on wlan0` | arpwatch: logs new devices and ARP changes (spoofing) |
| `zerosec audit` | Lynis hardening audit, report in `~/loot/audit` |
| `zerosec update` | Full system upgrade (Raspberry Pi OS and tools) |
| `zerosec self-update [--check]` | Update ZeroSec itself from its git repository (see below) |

Run long jobs inside `tmux` so they survive a dropped SSH session. The login
user is in the `wireshark` group, so `tshark`/`dumpcap` capture without sudo.

### Updating

There are two kinds of update:

* **Raspberry Pi OS and the tools** (kernel, nmap, …) come from Raspberry
  Pi's package servers. Security updates install by themselves every day;
  `sudo zerosec update` installs everything now.
* **ZeroSec itself** (the `zerosec` command, firewall rules, hardening
  settings, scripts) comes from this git repository:

  ```bash
  sudo zerosec self-update --check   # what would change
  sudo zerosec self-update           # install it
  ```

  It downloads the branch the image was built from (set in
  `/etc/zerosec/update.conf`; `ZS_UPDATE_REPO`/`ZS_UPDATE_REF` in
  `build.conf`), replaces the files listed in
  [`stage-zerosec/update.manifest`](stage-zerosec/update.manifest) that
  changed, installs packages newly added to the package lists, and runs new
  one-time steps from [`stage-zerosec/update.d/`](stage-zerosec/update.d/).
  Replaced files are backed up in `/var/backups/zerosec/`. If the new SSH or
  firewall configuration fails its check, the old files are put back and
  nothing changes. Wi-Fi, keys, passwords and `~/loot` are never touched. A
  history is kept in `/var/log/zerosec-update.log`.

  Only a rebuild changes the base system itself (Debian version, partitions).

Self-update runs code from the repository as root, so whoever can push to
that branch controls every Pi that updates from it. Point `ZS_UPDATE_REPO` at
a repository only you can push to, and keep it HTTPS.

### Wi-Fi monitor mode needs a USB adapter

The built-in Broadcom chip can't do monitor mode or packet injection with
stock firmware. For aircrack-ng, wifite, hcxdumptool or kismet use a USB
adapter whose driver is in the kernel, for example one based on the
**Atheros AR9271** (`ath9k_htc`) or **MediaTek MT7612U / MT7610U** (`mt76`).
The Zero W has a single USB data port, so:

1. `zerosec usb host`, then reboot: the port now takes USB devices, and the USB
   network link is gone. Reach the Pi over Wi-Fi or the serial console.
2. Connect the adapter through a micro-USB OTG adapter (or an OTG hub), and
   power the Pi from the PWR port.
3. `zerosec monitor wlan1 start`.

`zerosec usb gadget` and a reboot bring the USB network link back.

## Security design

**Firewall** (`/etc/nftables.conf`, table `inet zerosec`):

* Inbound: drop by default. Allowed: replies to the Pi's own connections,
  ping (rate-limited), ICMPv6, DHCP replies, mDNS, and SSH from anywhere at
  6 new connections a minute per source address.
* Management links (`usb0`, plus `wlan0` while the setup hotspot is up): SSH
  without rate limit, DHCP and DNS served by the Pi.
* Forwarding: dropped, except from management links, so tools on your laptop
  can reach the network the Pi is on through the USB link.
* Outbound: unrestricted (it's a testing device).
* Reload with `zerosec fw on`, not `systemctl restart nftables`: the latter
  flushes every table, fail2ban's included.

Packet capture and raw-socket tools (nmap, arp-scan, tcpdump) see traffic
before the firewall, so it doesn't get in their way. Programs that listen for
connections (reverse shells, rogue services) need `zerosec fw open PORT`.

**SSH**: keys only (when built with a key), no root login, 3 tries per
connection, banner, fail2ban blocks an address after 6 failed logins in
10 minutes (10 min at first, doubling for repeat offenders, at most a day).
A key that's refused doesn't count, so a client with the wrong key can't
lock you out. The USB and hotspot subnets are never blocked; `UNBAN=yes` in
`zerosec.txt` lifts every block.

**System**: kernel pointer and dmesg restrictions, ptrace scope, hardened BPF
JIT, protected links/FIFOs, no ICMP redirects or source routing, loose
reverse-path filtering, SYN cookies; journal size capped for the SD card;
daily security updates (`unattended-upgrades`, configured for the Raspbian and
Raspberry Pi archives, which Debian's defaults don't cover); Bluetooth,
audio, camera and display detection off; GPU memory cut to 32 MB.

**Privacy**: Wi-Fi uses a random MAC address while scanning and a stable
random one per network (set `WIFI_MAC=permanent` in `zerosec.txt` if an
access point filters MACs), plus IPv6 privacy addresses. The setup hotspot
password and Wi-Fi keys are erased from the boot partition after use and kept
only root-readable on the Pi.

**Wi-Fi power saving** is off: on the Pi Zero W it makes the Pi unreachable
for seconds at a time.

**Physical access** to the SD card or the serial pins is full access: anyone
can edit `zerosec.txt` or log in on the console with the password. Keep the
device with you, and use full-disk encryption if that matters for your use.

## Repository layout

```
zerosec/
├── build.sh                    clones pi-gen, writes its config, builds
├── build.conf.example          your settings (copy to build.conf)
└── stage-zerosec/              custom pi-gen stage, run after stage2 (Lite)
    ├── 00-tools/               core packages, debconf answers, optional tools list
    ├── 01-hardening/           SSH, sysctl, nftables, fail2ban, updates, config.txt
    ├── 02-network/             USB gadget, zerosec.txt, setup hotspot, NM defaults
    ├── 03-cli/                 the zerosec command and zerosec-update
    ├── 04-finalise/            release file, groups, ~/loot, self-update state
    ├── update.manifest         files that "zerosec self-update" installs
    └── update.d/               one-time steps for self-update
```

To add packages, edit `stage-zerosec/00-tools/00-packages` (build fails if one
is missing) or `files/tools-optional.list` (skipped if missing; the list of
skipped packages is in `/etc/zerosec/skipped-packages.txt` on the device).
pi-gen's conventions for stage directories are described in its
[README](https://github.com/RPi-Distro/pi-gen#how-the-build-process-works).

## Troubleshooting

| Problem | Fix |
|---|---|
| No new network adapter on the laptop | Use the port marked **USB**, and a data cable (many micro-USB cables are charge-only). Give the first boot 3 minutes. On Windows see [rpi-usb-gadget's notes](https://github.com/raspberrypi/rpi-usb-gadget#windows-setup--troubleshooting-ics--rndis) |
| `zerosec.local` doesn't resolve | Use `10.12.194.1` over USB. Windows needs Bonjour or a recent build for `.local` |
| Wi-Fi doesn't connect | Read `zerosec-setup.log` on the boot partition. `WIFI_COUNTRY` must be set once. 2.4 GHz networks only |
| Locked out of SSH | Put the card in a computer, set `SSH_PUBKEY` and/or `USER_PASSWORD` and `SSH_KEY_ONLY=no` in `zerosec.txt`, boot |
| `Connection refused` after failed logins (blocked by fail2ban) | Wait 10 minutes, connect over USB (never blocked), or put `UNBAN=yes` in `zerosec.txt` on the SD card and boot |
| Pi drops off Wi-Fi, `.local` stops resolving | Wi-Fi power saving: off in images built after 2026-12-19; on older ones run `sudo zerosec self-update` and reboot. Meanwhile use the router's name (`zerosec.home`/`zerosec.lan`) or the IP |
| Build fails on a package | Move it from `00-packages` to `tools-optional.list` |
| Throttling warning in `zerosec status` | The power supply or cable is too weak: use 5 V / 1.2 A or more |
