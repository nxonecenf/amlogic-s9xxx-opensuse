#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/common.sh"

BASE_IMG="${1:?Provide path to base Armbian image (.img)}"
MODE="${2:-server}"
LOCAL_ROOTFS="${3:-}"

if [[ "$MODE" != "server" && "$MODE" != "xfce" && "$MODE" != "lxqt" ]]; then
  echo "[ERROR] Invalid mode: '$MODE'. Use 'server', 'xfce', or 'lxqt'."
  exit 1
fi

ROOTFS_URL="https://download.opensuse.org/ports/aarch64/tumbleweed/appliances/openSUSE-Tumbleweed-ARM-JeOS.aarch64-rootfs.aarch64.tar.xz"
OUT_IMG="openSUSE-Tumbleweed-${MODE^^}-Amlogic-$(date +%Y%m%d).img"
EXTRA_MB=$([[ "$MODE" == "server" ]] && echo 2600 || echo 4600)

init_builder "$BASE_IMG" "$OUT_IMG" "$ROOTFS_URL" "$EXTRA_MB" "$LOCAL_ROOTFS"
prepare_rootfs_and_image

run_in_chroot "
  echo 'opensuse-tumbleweed' > /etc/hostname
  echo 'root:${ROOT_PASS}' | chpasswd

  zypper --non-interactive addlock 'kernel-*' 'u-boot-*' 'grub2*'
  zypper --non-interactive --gpg-auto-import-keys refresh
  zypper --non-interactive dup --no-recommends

  zypper --non-interactive install --no-recommends \
    NetworkManager NetworkManager-tui wpa_supplicant \
    openssh openssh-server chrony sudo htop nano curl wget iproute2 usbutils

  for kdir in /usr/lib/modules/* /lib/modules/*; do
    [ -d \"\$kdir\" ] && depmod -a \"\$(basename \"\$kdir\")\" || true
  done

  if [ '${MODE}' != 'server' ]; then
    zypper --non-interactive install --no-recommends \
      xorg-x11-server xorg-x11-driver-video xinit dbus-1-x11 polkit \
      Mesa Mesa-dri Mesa-libGL1 Mesa-libEGL1 Mesa-demo-x \
      lightdm lightdm-gtk-greeter dejavu-fonts alsa-utils NetworkManager-applet

    if [ '${MODE}' = 'lxqt' ]; then
      zypper --non-interactive install --no-recommends -t pattern lxqt
    else
      zypper --non-interactive install --no-recommends -t pattern xfce
    fi

    cat <<'ZRAM_EOF' > /etc/systemd/system/zram-swap.service
[Unit]
Description=Configure ZRAM Swap for Low-RAM STB
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash -c 'modprobe zram && SIZE=\$(awk \"/MemTotal/ {printf \\\"%.0fK\\\", \\\$2 * 0.75}\" /proc/meminfo) && zramctl /dev/zram0 --algorithm zstd --size \"\$SIZE\" && mkswap /dev/zram0 && swapon -p 100 /dev/zram0'
ExecStop=/bin/bash -c 'swapoff /dev/zram0 && zramctl --reset /dev/zram0'

[Install]
WantedBy=multi-user.target
ZRAM_EOF

    systemctl enable lightdm zram-swap.service
    systemctl set-default graphical.target
  else
    systemctl set-default multi-user.target
  fi

  mkdir -p /etc/ssh/sshd_config.d
  echo 'PermitRootLogin yes' > /etc/ssh/sshd_config.d/99-stb.conf

  systemctl disable wicked systemd-networkd systemd-resolved 2>/dev/null || true
  systemctl enable NetworkManager sshd chronyd
  zypper --non-interactive clean --all
"
