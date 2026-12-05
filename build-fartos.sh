#!/usr/bin/env bash
# ============================================================================
#  FartOS image builder  -  terminal-only, minimal Debian for Raspberry Pi 3 B+
#
#  Produces:  fartos.img   (flash it to a USB stick or SD card)
#
#  Run on any Debian/Ubuntu Linux machine or VM (x86_64 or arm64) with internet:
#      sudo bash build-fartos.sh
#
#  Options (environment variables):
#      IMG=fartos.img  SIZE_MB=2048  SUITE=bookworm
#      FARTOS_USER=fartos  FARTOS_PASS=fartos  FORCE_PW_CHANGE=1  COMPRESS=0
#
#  Login after first boot:  user "fartos" / password "fartos" (you must change it)
# ============================================================================
set -euo pipefail

IMG="${IMG:-fartos.img}"
SIZE_MB="${SIZE_MB:-2048}"
SUITE="${SUITE:-bookworm}"
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
FARTOS_USER="${FARTOS_USER:-fartos}"
FARTOS_PASS="${FARTOS_PASS:-fartos}"
FORCE_PW_CHANGE="${FORCE_PW_CHANGE:-1}"
COMPRESS="${COMPRESS:-0}"

if [ "$(id -u)" -ne 0 ]; then exec sudo -E bash "$0" "$@"; fi

say() { printf '\n\033[1;32m[FartOS]\033[0m %s\n' "$*"; }

say "Installing build tools"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y debootstrap parted dosfstools e2fsprogs xz-utils \
    util-linux debian-archive-keyring gawk
# newer Ubuntu replaced qemu-user-static with qemu-user-binfmt
if apt-cache policy qemu-user-static 2>/dev/null | grep -q 'Candidate: [0-9]'; then
    apt-get install -y qemu-user-static binfmt-support
else
    apt-get install -y qemu-user qemu-user-binfmt
fi
# make sure arm64 emulation is registered (needed to run the Pi system on a PC)
if [ "$(uname -m)" != "aarch64" ]; then
    mountpoint -q /proc/sys/fs/binfmt_misc || \
        mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
    if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
        update-binfmts --enable qemu-aarch64 >/dev/null 2>&1 || \
            systemctl restart systemd-binfmt >/dev/null 2>&1 || true
    fi
    if [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
        echo "ERROR: arm64 emulation (binfmt) is not active in this Linux."
        echo "Try the VirtualBox Ubuntu VM instead, or run: sudo systemctl restart systemd-binfmt"
        exit 1
    fi
fi

ROOT=""; LOOP=""
cleanup() {
    set +e
    if [ -n "$ROOT" ]; then
        for m in dev/pts dev proc sys boot/firmware ""; do
            umount -l "$ROOT/$m" 2>/dev/null
        done
        rmdir "$ROOT" 2>/dev/null
    fi
    [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
}
trap cleanup EXIT

# ---------------------------------------------------------------- disk image
say "Creating $IMG (${SIZE_MB} MB)"
rm -f "$IMG"
truncate -s "${SIZE_MB}M" "$IMG"
parted -s "$IMG" mklabel msdos \
    mkpart primary fat32 4MiB 260MiB \
    mkpart primary ext4 260MiB 100%
LOOP="$(losetup --find --show --partscan "$IMG")"
partprobe "$LOOP" 2>/dev/null || true
for _ in 1 2 3 4 5; do [ -b "${LOOP}p2" ] && break; sleep 1; done

mkfs.vfat -F 32 -n FARTOSBOOT "${LOOP}p1"
mkfs.ext4 -F -L FARTOSROOT -O ^64bit "${LOOP}p2" >/dev/null

ROOT="$(mktemp -d)"
mount "${LOOP}p2" "$ROOT"
mkdir -p "$ROOT/boot/firmware"
mount "${LOOP}p1" "$ROOT/boot/firmware"

# ----------------------------------------------------------------- base system
say "Bootstrapping Debian $SUITE (arm64) - this takes a few minutes"
debootstrap --arch=arm64 --variant=minbase \
    --include=systemd-sysv,udev,dbus,ca-certificates,gnupg \
    "$SUITE" "$ROOT" "$MIRROR"

cp /usr/bin/qemu-aarch64-static "$ROOT/usr/bin/" 2>/dev/null || true

# apt: all components, so almost everything installs; no bloat
cat > "$ROOT/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main contrib non-free non-free-firmware
deb $MIRROR $SUITE-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security $SUITE-security main contrib non-free non-free-firmware
EOF
cat > "$ROOT/etc/apt/apt.conf.d/01fartos" <<'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests "false";
EOF
cat > "$ROOT/etc/dpkg/dpkg.cfg.d/01_fartos_slim" <<'EOF'
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/info/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/en*
EOF

# identity, fstab, boot settings
echo fartos > "$ROOT/etc/hostname"
printf '127.0.0.1 localhost\n127.0.1.1 fartos\n::1 localhost ip6-localhost ip6-loopback\n' > "$ROOT/etc/hosts"
cat > "$ROOT/etc/fstab" <<'EOF'
LABEL=FARTOSROOT  /              ext4  defaults,noatime  0 1
LABEL=FARTOSBOOT  /boot/firmware vfat  defaults,noatime  0 2
EOF
echo 'LANG=C.UTF-8' > "$ROOT/etc/default/locale"
cat > "$ROOT/etc/default/raspi-firmware" <<'EOF'
CMDLINE="console=tty1 console=serial0,115200 rootwait fsck.repair=yes quiet"
ROOTPART="LABEL=FARTOSROOT"
EOF

# network: wired DHCP + Wi-Fi (wlan0) DHCP via systemd-networkd
mkdir -p "$ROOT/etc/systemd/network" "$ROOT/etc/wpa_supplicant"
cat > "$ROOT/etc/systemd/network/10-wired.network" <<'EOF'
[Match]
Name=e*
[Network]
DHCP=yes
[DHCPv4]
RouteMetric=100
EOF
cat > "$ROOT/etc/systemd/network/20-wireless.network" <<'EOF'
[Match]
Name=w*
[Network]
DHCP=yes
[DHCPv4]
RouteMetric=600
EOF
cat > "$ROOT/etc/wpa_supplicant/wpa_supplicant-wlan0.conf" <<'EOF'
ctrl_interface=DIR=/run/wpa_supplicant GROUP=netdev
update_config=1
country=US
EOF
chmod 600 "$ROOT/etc/wpa_supplicant/wpa_supplicant-wlan0.conf"

# journal in RAM (saves USB/SD writes)
mkdir -p "$ROOT/etc/systemd/journald.conf.d"
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=16M\n' > "$ROOT/etc/systemd/journald.conf.d/fartos.conf"

# ------------------------------------------------------------- branding / HUD
say "Generating the rotating cube and FartOS logo"
mkdir -p "$ROOT/usr/share/fartos"

# 48 pre-rendered frames of a spinning, depth-shaded wireframe cube (22x11 chars each)
awk -v N=48 -v W=22 -v H=11 '
BEGIN {
  pi = 3.14159265358979
  split("-1 -1 -1 1 -1 -1 1 1 -1 -1 1 -1 -1 -1 1 1 -1 1 1 1 1 -1 1 1", v, " ")
  split("0 1 1 2 2 3 3 0 4 5 5 6 6 7 7 4 0 4 1 5 2 6 3 7", e, " ")
  for (f = 0; f < N; f++) {
    a = 2*pi*f/N; b = 0.55 + 0.35*sin(2*pi*f/N)
    ca = cos(a); sa = sin(a); cb = cos(b); sb = sin(b)
    for (i = 0; i < 8; i++) {
      x = v[i*3+1]; y = v[i*3+2]; z = v[i*3+3]
      x1 = x*ca + z*sa;  z1 = -x*sa + z*ca
      y1 = y*cb - z1*sb; z2 = y*sb + z1*cb
      RX[i] = x1; RY[i] = y1; RZ[i] = z2
    }
    for (r = 0; r < H; r++) for (c = 0; c < W; c++) { G[r,c] = " "; ZB[r,c] = 99 }
    for (k = 0; k < 12; k++) {
      p = e[k*2+1]; q = e[k*2+2]
      for (s = 0; s <= 60; s++) {
        t = s/60
        x = RX[p] + (RX[q]-RX[p])*t
        y = RY[p] + (RY[q]-RY[p])*t
        z = RZ[p] + (RZ[q]-RZ[p])*t
        sc = 6/(6+z)
        cc = int(W/2 + x*sc*4 + 0.5); rr = int(H/2 + y*sc*2 + 0.5)
        if (cc >= 0 && cc < W && rr >= 0 && rr < H && z < ZB[rr,cc]) {
          ZB[rr,cc] = z
          G[rr,cc] = (z < -0.6) ? "#" : ((z < 0.6) ? "+" : ".")
        }
      }
    }
    for (r = 0; r < H; r++) { line = ""; for (c = 0; c < W; c++) line = line G[r,c]; print line }
  }
}' > "$ROOT/usr/share/fartos/cube.frames"

# FartOS logo, 5 rows x 40 cols
FA=( ' _____ ' '|  ___|' '| |_   ' '|  _|  ' '|_|    ')
FB=( '       ' '  __ _ ' ' / _` |' '| (_| |' ' \__,_|')
FC=( '       ' ' _ __  ' "| '__| " '| |    ' '|_|    ')
FD=( ' _   ' '| |_ ' '| __|' '| |_ ' ' \__|')
FE=( '  ___  ' ' / _ \ ' '| | | |' '| |_| |' ' \___/ ')
FF=( ' ____  ' '/ ___| ' '\___ \ ' ' ___) |' '|____/ ')
: > "$ROOT/usr/share/fartos/banner.txt"
for i in 0 1 2 3 4; do
    printf '%s%s%s%s%s%s\n' "${FA[i]}" "${FB[i]}" "${FC[i]}" "${FD[i]}" "${FE[i]}" "${FF[i]}" \
        >> "$ROOT/usr/share/fartos/banner.txt"
done

# The HUD: a tiny background process per terminal that repaints the cube + logo in
# the top-right corner ~8x a second.  Because it repaints constantly, `clear` and
# scrolling can't get rid of it.  It pauses itself while nano/vim/htop/less/man/tmux
# own the screen so it doesn't scribble over them.
cat > "$ROOT/usr/local/bin/fartos-hud" <<'HUD'
#!/bin/bash
TTY="$1"; SHPID="$2"
[ -n "$TTY" ] && [ -w "$TTY" ] && [ -n "$SHPID" ] || exit 1
D=/usr/share/fartos
LOCK="/tmp/.fartos-hud.${TTY//\//_}"
if [ -r "$LOCK" ] && [ -d "/proc/$(cat "$LOCK" 2>/dev/null)" ]; then exit 0; fi
echo $$ > "$LOCK" 2>/dev/null
trap 'rm -f "$LOCK"' EXIT
mapfile -t FR < "$D/cube.frames"
mapfile -t BN < "$D/banner.txt"
ESC=$'\e'
H=11; W=22; BW=40; BH=${#BN[@]}; TOP=$(( (H-BH)/2 ))
NF=$(( ${#FR[@]} / H ))
BLANK=$(printf '%*s' "$BW" '')
PAUSE=" nano vi vim htop top less man tmux mc "
i=0; n=0; rows=0; cols=0
while [ -d "/proc/$SHPID" ]; do
    if (( n % 8 == 0 )); then
        read -r rows cols < <(stty size < "$TTY" 2>/dev/null) || true
    fi
    n=$((n+1))
    # is a fullscreen program in the foreground of this terminal?
    busy=0
    if stat=$(</proc/$SHPID/stat); then
        set -- ${stat##*) }
        c=""; read -r c < "/proc/${6:-0}/comm" 2>/dev/null || true
        [[ "$PAUSE" == *" $c "* ]] && busy=1
    fi
    if (( !busy && cols >= W+2 && rows >= H+3 )); then
        wide=0; L=$(( cols - W + 1 ))
        if (( cols >= W+2+BW )); then wide=1; L=$(( cols - (W+2+BW) + 1 )); fi
        base=$(( i*H ))
        out="${ESC}7${ESC}[?7l"
        for (( r=0; r<H; r++ )); do
            out+="${ESC}[$((r+1));${L}H${ESC}[1;36m${FR[base+r]}"
            if (( wide )); then
                t=$BLANK
                (( r>=TOP && r<TOP+BH )) && t=${BN[r-TOP]}
                out+="${ESC}[1;32m  ${t}"
            fi
        done
        out+="${ESC}[0m${ESC}[?7h${ESC}8"
        printf '%s' "$out" > "$TTY" 2>/dev/null || exit 0
    fi
    i=$(( (i+1) % NF ))
    sleep 0.12
done
HUD
chmod +x "$ROOT/usr/local/bin/fartos-hud"

# shell setup, sourced by every interactive bash (login shells, tmux panes, ssh)
cat > "$ROOT/etc/fartos.bashrc" <<'EOF'
# --- FartOS shell setup ---
PROMPT_COMMAND='__st=$?; [ $__st -eq 0 ] && __st= || __st="[$__st] "'
PS1='\[\e[1;32m\]\u@fartos\[\e[0m\] \[\e[1;34m\]\w\[\e[0m\] \[\e[1;31m\]${__st}\[\e[1;32m\]~>\[\e[0m\] '
alias ll='ls -alF --color=auto'
alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias update='fartos update'
alias t='tmux new-session -A -s main'

# spinning cube + FartOS logo, pinned top-right
if [[ $- == *i* && -t 1 && -z "${FARTOS_NOHUD-}" && "${TERM-}" != dumb && ! -e "$HOME/.fartos-nohud" ]]; then
    __t=$(tty 2>/dev/null)
    [[ "$__t" == /dev/* ]] && setsid -f /usr/local/bin/fartos-hud "$__t" $$ </dev/null >/dev/null 2>&1
    unset __t
fi
EOF

cat > "$ROOT/etc/tmux.conf" <<'EOF'
# FartOS tmux
set -g default-terminal "screen-256color"
set -g mouse on
set -g history-limit 10000
set -g base-index 1
setw -g pane-base-index 1
set -g escape-time 10
set -g status-interval 5
set -g status-style "bg=colour22,fg=colour46"
set -g status-left-length 30
set -g status-left "#[bold,bg=colour46,fg=black] FartOS #[default] #S "
set -g status-right "#[fg=colour46]#H  %H:%M "
setw -g window-status-current-style "bold,bg=colour46,fg=black"
set -g pane-active-border-style "fg=colour46"
bind | split-window -h -c "#{pane_current_path}"
bind - split-window -v -c "#{pane_current_path}"
bind r source-file /etc/tmux.conf \; display "FartOS config reloaded"
EOF

printf 'FartOS \\n \\l\n\n' > "$ROOT/etc/issue"
cat > "$ROOT/etc/motd" <<'EOF'

  Welcome to FartOS - lightweight terminal OS for the Raspberry Pi

  fartos help          FartOS helper commands (wifi, install, update, toot...)
  t                    tmux session (splits: Ctrl-b | and Ctrl-b -)
  sudo larpstarterpack install the LARP starter pack of security tools
  sudo apt install <pkg>   anything from Debian

EOF

# helper command
cat > "$ROOT/usr/local/bin/fartos" <<'EOF'
#!/bin/bash
cmd="${1:-help}"; [ $# -gt 0 ] && shift
case "$cmd" in
  install)
    [ $# -gt 0 ] || { echo "usage: fartos install <package...>"; exit 1; }
    sudo apt-get update && sudo apt-get install -y "$@" ;;
  remove)
    [ $# -gt 0 ] || { echo "usage: fartos remove <package...>"; exit 1; }
    sudo apt-get remove --purge -y "$@" && sudo apt-get autoremove -y ;;
  search)
    [ $# -gt 0 ] || { echo "usage: fartos search <term>"; exit 1; }
    apt-cache search "$@" ;;
  update)
    sudo apt-get update && sudo apt-get full-upgrade -y && sudo apt-get autoremove -y ;;
  wifi)
    ssid="$1"; pass="$2"
    [ -n "$ssid" ] || { echo "usage: fartos wifi <SSID> [password]"; exit 1; }
    sudo rfkill unblock wifi 2>/dev/null
    {
      printf 'ctrl_interface=DIR=/run/wpa_supplicant GROUP=netdev\nupdate_config=1\ncountry=%s\n\n' "${FARTOS_WIFI_COUNTRY:-US}"
      if [ -n "$pass" ]; then wpa_passphrase "$ssid" "$pass"
      else printf 'network={\n\tssid="%s"\n\tkey_mgmt=NONE\n}\n' "$ssid"; fi
    } | sudo tee /etc/wpa_supplicant/wpa_supplicant-wlan0.conf >/dev/null
    sudo chmod 600 /etc/wpa_supplicant/wpa_supplicant-wlan0.conf
    sudo systemctl restart wpa_supplicant@wlan0 systemd-networkd
    echo "Connecting... check with: fartos ip" ;;
  ip)
    ip -br addr ;;
  info)
    echo "FartOS on $(tr -d '\0' </proc/device-tree/model 2>/dev/null)"
    uname -srm; echo; free -h; echo; df -h /; echo; ip -br addr ;;
  hud)
    case "$1" in
      off) touch "$HOME/.fartos-nohud"; pkill -f "fartos-hud $(tty)"; echo "HUD off (type clear)";;
      on)  rm -f "$HOME/.fartos-nohud"; setsid -f /usr/local/bin/fartos-hud "$(tty)" "$PPID" </dev/null >/dev/null 2>&1; echo "HUD on";;
      *)   echo "usage: fartos hud on|off";;
    esac ;;
  toot)
    m=("pfffbbbt." "Loading... please hold your breath." "Kernel panic? No, just a kernel toot."
       "Silent but deadly: sudo." "That was not a segfault." "Warning: unstable release (fresh).")
    echo "${m[RANDOM % ${#m[@]}]}" ;;
  help|*)
    cat <<H
FartOS helper
  fartos install <pkgs>    apt install (refreshes package lists first)
  fartos remove <pkgs>     remove packages
  fartos search <term>     search packages
  fartos update            update the whole system
  fartos wifi <SSID> [pw]  connect to Wi-Fi
  fartos ip                show IP addresses
  fartos info              system info
  fartos hud on|off        toggle the cube + logo
  fartos toot              ...
  t                        start/attach tmux
  sudo larpstarterpack     install the LARP starter pack
H
    ;;
esac
EOF
chmod +x "$ROOT/usr/local/bin/fartos"

# the LARP starter pack installer
cat > "$ROOT/usr/local/bin/larpstarterpack" <<'EOF'
#!/bin/bash
if [ "$(id -u)" -ne 0 ]; then echo "Run it as root:  sudo larpstarterpack"; exit 1; fi
export DEBIAN_FRONTEND=noninteractive
g=$'\e[1;32m'; r=$'\e[1;31m'; n=$'\e[0m'
OK=(); FAIL=()

echo "${g}[FartOS]${n} LARP starter pack - use only on systems you own or are authorised to test."
apt-get update || echo "${r}apt update failed (no internet?)${n}"

apt_i() { apt-get install -y "$@"; }

gobuster_i() {
    apt-get install -y gobuster && return 0
    local a; case "$(dpkg --print-architecture)" in
        arm64) a=arm64;; armhf) a=armv6;; amd64) a=x86_64;; *) return 1;; esac
    curl -fsSL "https://github.com/OJ/gobuster/releases/latest/download/gobuster_Linux_${a}.tar.gz" \
        | tar -xz -C /usr/local/bin gobuster
}

metasploit_i() {
    apt-get install -y gnupg curl || return 1
    install -d -m 0755 /usr/share/keyrings
    curl -fsSL https://apt.metasploit.com/metasploit-framework.gpg.key \
        | gpg --dearmor --yes -o /usr/share/keyrings/metasploit-framework.gpg || return 1
    echo "deb [signed-by=/usr/share/keyrings/metasploit-framework.gpg] https://downloads.metasploit.com/data/releases/metasploit-framework/apt lucid main" \
        > /etc/apt/sources.list.d/metasploit-framework.list
    apt-get update && apt-get install -y metasploit-framework && return 0
    rm -f /etc/apt/sources.list.d/metasploit-framework.list
    return 1
}

try() {
    local name="$1"; shift
    echo; echo "${g}==>${n} $name"
    if "$@"; then OK+=("$name"); else FAIL+=("$name"); fi
}

try "1.  Nmap"               apt_i nmap
try "2.  Netcat"             apt_i netcat-openbsd
try "3.  Gobuster"           gobuster_i
try "4.  Nikto"              apt_i nikto
try "5.  SQLmap"             apt_i sqlmap
try "6.  tcpdump"            apt_i tcpdump
try "7.  John the Ripper"    apt_i john
try "8.  Hydra"              apt_i hydra
try "9.  Metasploit"         metasploit_i
try "10. Aircrack-ng"        apt_i aircrack-ng

echo; echo "${g}=== LARP starter pack summary ===${n}"
for x in "${OK[@]}";   do echo "  ${g}OK${n}    $x"; done
for x in "${FAIL[@]}"; do echo "  ${r}FAIL${n}  $x"; done
[ ${#FAIL[@]} -eq 0 ] || echo "Re-run 'sudo larpstarterpack' to retry; installed tools are skipped quickly."
echo "Commands: nmap nc gobuster nikto sqlmap tcpdump john hydra msfconsole aircrack-ng"
EOF
chmod +x "$ROOT/usr/local/bin/larpstarterpack"

# first boot: grow root partition to fill the USB stick, fresh SSH host keys
mkdir -p "$ROOT/usr/local/sbin"
cat > "$ROOT/usr/local/sbin/fartos-firstboot" <<'EOF'
#!/bin/bash
ROOTDEV="$(findmnt -n -o SOURCE /)"
DISK="/dev/$(lsblk -n -o PKNAME "$ROOTDEV" | head -n1)"
PARTNUM="$(cat /sys/class/block/"$(basename "$ROOTDEV")"/partition)"
echo ", +" | sfdisk --no-reread -N "$PARTNUM" "$DISK" >/dev/null 2>&1
partx -u "$DISK" 2>/dev/null || partprobe "$DISK" 2>/dev/null
resize2fs "$ROOTDEV" 2>/dev/null
ssh-keygen -A
touch /var/lib/fartos-firstboot.done
exit 0
EOF
chmod +x "$ROOT/usr/local/sbin/fartos-firstboot"
cat > "$ROOT/etc/systemd/system/fartos-firstboot.service" <<'EOF'
[Unit]
Description=FartOS first boot setup
ConditionPathExists=!/var/lib/fartos-firstboot.done
After=local-fs.target
Before=ssh.service systemd-networkd.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/fartos-firstboot

[Install]
WantedBy=multi-user.target
EOF

# ---------------------------------------------------------- install in chroot
say "Installing kernel, firmware and tools"
printf '#!/bin/sh\nexit 101\n' > "$ROOT/usr/sbin/policy-rc.d"; chmod +x "$ROOT/usr/sbin/policy-rc.d"
rm -f "$ROOT/etc/resolv.conf"; echo "nameserver 1.1.1.1" > "$ROOT/etc/resolv.conf"
mount --bind /dev     "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
mount -t proc proc    "$ROOT/proc"
mount -t sysfs sys    "$ROOT/sys"

cat > "$ROOT/tmp/stage2.sh" <<'EOF'
#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive LC_ALL=C LANG=C
apt-get update
apt-get install -y --no-install-recommends \
    linux-image-arm64 raspi-firmware initramfs-tools firmware-brcm80211 \
    systemd-resolved systemd-timesyncd wpasupplicant wireless-regdb iw rfkill \
    iproute2 iputils-ping net-tools dnsutils curl wget \
    openssh-server sudo nano less htop procps kmod usbutils bash-completion \
    e2fsprogs dosfstools parted tmux

# every new user (and root) gets the FartOS shell setup + HUD
echo '. /etc/fartos.bashrc' >> /etc/skel/.bashrc
echo '. /etc/fartos.bashrc' >> /root/.bashrc

# user (sudo enabled), root login locked
useradd -m -s /bin/bash -G sudo,adm,dialout,plugdev,netdev,video "$FARTOS_USER" 2>/dev/null \
  || useradd -m -s /bin/bash -G sudo,adm,dialout,plugdev,video "$FARTOS_USER"
echo "$FARTOS_USER:$FARTOS_PASS" | chpasswd
passwd -l root
[ "$FORCE_PW_CHANGE" = "1" ] && chage -d 0 "$FARTOS_USER"

# branding
rm -f /etc/os-release
cat > /etc/os-release <<OSR
PRETTY_NAME="FartOS 1.0 (Debian base)"
NAME="FartOS"
VERSION_ID="1.0"
VERSION="1.0"
ID=debian
ID_LIKE=debian
HOME_URL="https://example.invalid/fartos"
OSR

# services
systemctl enable systemd-networkd systemd-resolved systemd-timesyncd ssh \
    wpa_supplicant@wlan0.service fartos-firstboot.service
systemctl disable wpa_supplicant.service 2>/dev/null || true
systemctl mask systemd-networkd-wait-online.service
rm -f /etc/ssh/ssh_host_*     # regenerated on first boot

# keep the image small and unique per device
apt-get clean
rm -rf /var/lib/apt/lists/* /tmp/stage2.sh /usr/sbin/policy-rc.d
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id
EOF
chmod +x "$ROOT/tmp/stage2.sh"
chroot "$ROOT" env FARTOS_USER="$FARTOS_USER" FARTOS_PASS="$FARTOS_PASS" \
    FORCE_PW_CHANGE="$FORCE_PW_CHANGE" /bin/bash /tmp/stage2.sh

# DNS via systemd-resolved at runtime
rm -f "$ROOT/etc/resolv.conf"
ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"

# make sure the Pi boots straight from the right partition
say "Finalising boot partition"
[ -f "$ROOT/boot/firmware/config.txt" ] || { echo "ERROR: firmware files missing in boot partition"; exit 1; }
echo "console=tty1 console=serial0,115200 root=LABEL=FARTOSROOT rootfstype=ext4 rootwait fsck.repair=yes quiet" \
    > "$ROOT/boot/firmware/cmdline.txt"
printf '\n[all]\ngpu_mem=16\ndisable_splash=1\n' >> "$ROOT/boot/firmware/config.txt"

rm -f "$ROOT/usr/bin/qemu-aarch64-static"
sync

# ---------------------------------------------------------------- tear down
for m in dev/pts dev proc sys boot/firmware ""; do umount "$ROOT/$m"; done
rmdir "$ROOT"; ROOT=""
losetup -d "$LOOP"; LOOP=""

if [ "$COMPRESS" = "1" ]; then
    say "Compressing"
    xz -T0 -k -f "$IMG"
fi

say "Done!  ->  $(pwd)/$IMG"
cat <<EOF

Flash it:
  * Windows/Mac/Linux: balenaEtcher or Raspberry Pi Imager ("Use custom") -> pick $IMG -> pick your USB stick
  * Linux:  sudo dd if=$IMG of=/dev/sdX bs=4M status=progress conv=fsync   (double-check sdX!)

First boot: log in as "$FARTOS_USER" / "$FARTOS_PASS" (you'll be asked to set a new password), then:
  fartos wifi MyNetwork MyPassword      (Wi-Fi; Ethernet works automatically)
  sudo larpstarterpack                  (nmap, nc, gobuster, nikto, sqlmap, tcpdump, john, hydra, metasploit, aircrack-ng)
  t                                     (tmux)
EOF
