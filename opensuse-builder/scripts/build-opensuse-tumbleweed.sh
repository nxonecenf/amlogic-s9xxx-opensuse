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

# Space-separated list: each URL is tried in order until one downloads.
ROOTFS_URL="https://download.opensuse.org/ports/aarch64/tumbleweed/appliances/openSUSE-Tumbleweed-ARM-JeOS.aarch64-rootfs.aarch64.tar.xz https://download.opensuse.org/ports/aarch64/tumbleweed/appliances/opensuse-tumbleweed-image.aarch64-networkd.tar.xz"
OUT_IMG="openSUSE-Tumbleweed-${MODE^^}-Amlogic-$(date +%Y%m%d).img"
EXTRA_MB=$([[ "$MODE" == "server" ]] && echo 2600 || echo 4600)

init_builder "$BASE_IMG" "$OUT_IMG" "$ROOTFS_URL" "$EXTRA_MB" "$LOCAL_ROOTFS"
prepare_rootfs_and_image
run_in_chroot "$CHROOT_DIR/provision.sh" DISTRO=tumbleweed "MODE=${MODE}" HOSTNAME_VALUE=opensuse-tumbleweed
