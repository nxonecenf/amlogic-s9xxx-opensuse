#!/bin/bash
# Runs INSIDE the openSUSE ARM64 chroot (via qemu-user-static on x86 hosts).
# Environment: DISTRO (jeos|leap|tumbleweed), MODE (server|xfce|lxqt),
#              ROOT_PASS, HOSTNAME_VALUE
set -euo pipefail

: "${DISTRO:?DISTRO is required}"
MODE="${MODE:-server}"
ROOT_PASS="${ROOT_PASS:-opensuse}"
HOSTNAME_VALUE="${HOSTNAME_VALUE:-opensuse}"

log() { echo "[provision] $*"; }

# zypper wrapper: tolerate informational exit codes and RPM scriptlet failures
# (scriptlets frequently misbehave under qemu-user emulation).
zy() {
  local rc=0
  zypper --non-interactive --gpg-auto-import-keys "$@" || rc=$?
  case "$rc" in
    0) return 0 ;;
    100|101|102|103|106|107)
      log "zypper $1 finished with code $rc (tolerated)"
      return 0 ;;
    *)
      log "ERROR: zypper $* failed with code $rc"
      return "$rc" ;;
  esac
}

# Install packages one by one; skip any that do not exist on this release.
zy_optional() {
  local p
  for p in "$@"; do
    zy install --no-recommends --allow-downgrade --force-resolution "$p" \
      || log "WARN: optional package '$p' skipped"
  done
}

# Install essential packages with solver flexibility.
#
# Point releases of openSUSE Leap sometimes publish an inconsistent repo index
# for a few hours (e.g. Leap 16.1 shipped openssh-clients pinned to an older
# crypto-policies build than the one already in the base image). A plain
# "zypper install" then aborts with code 4 and asks which conflict solution to
# pick, which kills the unattended build. Let the solver pick a working
# solution (downgrades allowed) instead, and fall back to one-by-one installs.
zy_solve() {
  local p
  if zy install --no-recommends --allow-downgrade --force-resolution "$@"; then
    return 0
  fi
  log "WARN: flexible install of ($*) failed, retrying package by package"
  for p in "$@"; do
    zy install --no-recommends --allow-downgrade --force-resolution "$p" \
      || log "WARN: package '$p' skipped after solver conflict"
  done
}

have_sshd() {
  [[ -x /usr/sbin/sshd || -x /usr/bin/sshd ]] || command -v sshd >/dev/null 2>&1
}

unit_exists() {
  [[ -e "/usr/lib/systemd/system/$1" || -e "/etc/systemd/system/$1" || -e "/lib/systemd/system/$1" ]]
}

enable_units() {
  local u
  for u in "$@"; do
    if unit_exists "$u"; then
      systemctl enable "$u" || log "WARN: could not enable $u"
    else
      log "WARN: unit $u not found, skipping"
    fi
  done
}

disable_units() {
  local u
  for u in "$@"; do
    if unit_exists "$u"; then systemctl disable "$u" 2>/dev/null || true; fi
  done
}

log "Distro=${DISTRO} Mode=${MODE}"
echo "$HOSTNAME_VALUE" > /etc/hostname

zy refresh || { log "WARN: zypper refresh failed, retrying once"; zy refresh; }
zy addlock 'kernel-*' 'u-boot-*' 'grub2*' || log "WARN: could not add package locks"

if [[ "$DISTRO" == "tumbleweed" ]]; then
  zy dup --no-recommends || log "WARN: zypper dup failed, continuing with the stock rootfs"
fi

# ---- Base packages ---------------------------------------------------------
if [[ "$DISTRO" == "jeos" ]]; then
  zy_solve openssh openssh-server
  zy_optional iproute2 iputils ca-certificates nano sudo kmod \
    systemd-network systemd-resolved shadow
else
  zy_solve NetworkManager openssh openssh-server
  zy_optional NetworkManager-tui wpa_supplicant chrony sudo \
    bash-completion curl wget htop nano tar gzip xz zstd iproute2 iputils \
    usbutils pciutils kmod shadow
  if [[ "$DISTRO" == "leap" ]]; then
    zy_optional firewalld
  fi
fi

# Never ship an image without SSH: if the solver could not install it, stop now
# instead of producing a headless box that cannot be reached over the network.
if ! have_sshd; then
  log "WARN: sshd missing, retrying with an explicit crypto-policies downgrade"
  zy install --no-recommends --allow-downgrade --force-resolution \
    crypto-policies crypto-policies-scripts openssh-clients openssh-server \
    || log "WARN: crypto-policies downgrade retry failed"
  if ! have_sshd; then
    zy install --no-recommends --allow-downgrade --force-resolution openssh || true
  fi
fi
if ! have_sshd; then
  log "ERROR: sshd is missing after package installation; cannot continue"
  exit 1
fi
log "OpenSSH server present: $(command -v sshd 2>/dev/null || echo /usr/sbin/sshd)"

# ---- Root password ---------------------------------------------------------
if command -v chpasswd >/dev/null 2>&1; then
  printf 'root:%s\n' "$ROOT_PASS" | chpasswd || log "WARN: chpasswd failed"
else
  log "WARN: chpasswd not available; root password left unchanged"
fi

# ---- Kernel module dependency maps (modules come from the OPHUB image) ------
if command -v depmod >/dev/null 2>&1; then
  for kdir in /usr/lib/modules/* /lib/modules/*; do
    [[ -d "$kdir" ]] && depmod -a "$(basename "$kdir")" || true
  done
fi

# ---- Networking ------------------------------------------------------------
if [[ "$DISTRO" == "jeos" ]]; then
  mkdir -p /etc/systemd/network
  cat > /etc/systemd/network/20-wired.network <<'NET'
[Match]
Name=e*

[Network]
DHCP=yes
NET
fi

# ---- Desktop ---------------------------------------------------------------
if [[ "$DISTRO" != "jeos" && "$MODE" != "server" ]]; then
  zy_optional xorg-x11-server xorg-x11-driver-video xinit dbus-1-x11 polkit \
    Mesa Mesa-dri Mesa-libGL1 Mesa-libEGL1 Mesa-demo-x \
    lightdm lightdm-gtk-greeter dejavu-fonts alsa-utils NetworkManager-applet

  case "$MODE" in
    lxqt) PATTERN="lxqt" ;;
    xfce) PATTERN="xfce" ;;
    *) log "ERROR: unknown MODE '$MODE'"; exit 1 ;;
  esac
  if ! zy install --no-recommends --allow-downgrade --force-resolution -t pattern "$PATTERN"; then
    log "WARN: pattern '$PATTERN' is unavailable, installing a minimal desktop instead"
    case "$PATTERN" in
      xfce) zy_optional xfce4-session xfwm4 xfdesktop xfce4-panel thunar dbus-1-x11 ;;
      lxqt) zy_optional lxqt-session lxqt-panel pcmanfm-qt openbox dbus-1-x11 ;;
    esac
  fi

  mkdir -p /usr/local/sbin
  cat > /usr/local/sbin/zram-swap-setup <<'ZRAM_SCRIPT'
#!/bin/bash
case "${1:-start}" in
  start)
    modprobe zram
    mem_kb=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
    size_kb=$(( mem_kb * 75 / 100 ))
    zramctl /dev/zram0 --algorithm zstd --size "${size_kb}K"
    mkswap /dev/zram0
    swapon -p 100 /dev/zram0
    ;;
  stop)
    swapoff /dev/zram0 || true
    zramctl --reset /dev/zram0 || true
    ;;
esac
ZRAM_SCRIPT
  chmod 0755 /usr/local/sbin/zram-swap-setup

  cat > /etc/systemd/system/zram-swap.service <<'ZRAM_UNIT'
[Unit]
Description=Configure ZRAM swap for low-RAM set-top boxes
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/zram-swap-setup start
ExecStop=/usr/local/sbin/zram-swap-setup stop

[Install]
WantedBy=multi-user.target
ZRAM_UNIT

  enable_units lightdm.service zram-swap.service
  systemctl set-default graphical.target || log "WARN: could not set graphical default target"
else
  systemctl set-default multi-user.target || log "WARN: could not set multi-user default target"
fi

# ---- SSH -------------------------------------------------------------------
mkdir -p /etc/ssh/sshd_config.d
echo 'PermitRootLogin yes' > /etc/ssh/sshd_config.d/99-stb.conf

# ---- Services --------------------------------------------------------------
if [[ "$DISTRO" == "jeos" ]]; then
  enable_units systemd-networkd.service systemd-resolved.service sshd.service
else
  disable_units wicked.service systemd-networkd.service systemd-resolved.service
  enable_units NetworkManager.service sshd.service chronyd.service
  if [[ "$DISTRO" == "leap" ]]; then enable_units firewalld.service; fi
fi

zypper --non-interactive clean --all || true
log "Provisioning finished."
