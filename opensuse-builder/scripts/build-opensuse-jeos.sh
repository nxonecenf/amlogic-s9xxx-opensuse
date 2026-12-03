#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/common.sh"

BASE_IMG="${1:?Provide path to base Armbian image (.img)}"
LOCAL_ROOTFS="${2:-}"
ROOTFS_URL="https://download.opensuse.org/distribution/openSUSE-current/appliances/opensuse-leap-image.aarch64-networkd.tar.xz"
OUT_IMG="openSUSE-JeOS-Amlogic-$(date +%Y%m%d).img"

init_builder "$BASE_IMG" "$OUT_IMG" "$ROOTFS_URL" 1400 "$LOCAL_ROOTFS"
prepare_rootfs_and_image

run_in_chroot "
  echo 'opensuse-jeos' > /etc/hostname
  echo 'root:${ROOT_PASS}' | chpasswd

  zypper --non-interactive --gpg-auto-import-keys refresh
  zypper --non-interactive addlock 'kernel-*' 'u-boot-*' 'grub2*'

  zypper --non-interactive install --no-recommends \
    systemd systemd-network systemd-resolved openssh openssh-server \
    iproute2 iputils ca-certificates nano sudo

  for kdir in /usr/lib/modules/* /lib/modules/*; do
    [ -d \"\$kdir\" ] && depmod -a \"\$(basename \"\$kdir\")\" || true
  done

  mkdir -p /etc/systemd/network
  cat <<'NET' > /etc/systemd/network/20-wired.network
[Match]
Name=e*

[Network]
DHCP=yes
NET

  mkdir -p /etc/ssh/sshd_config.d
  echo 'PermitRootLogin yes' > /etc/ssh/sshd_config.d/99-stb.conf

  systemctl enable systemd-networkd systemd-resolved sshd
  zypper --non-interactive clean --all
"
