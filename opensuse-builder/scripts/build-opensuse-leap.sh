#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/common.sh"

BASE_IMG="${1:?Provide path to base Armbian image (.img)}"
MODE="${2:-server}"
LOCAL_ROOTFS="${3:-}"
[[ "$MODE" == "--desktop" ]] && MODE="xfce"

if [[ "$MODE" != "server" && "$MODE" != "xfce" && "$MODE" != "lxqt" ]]; then
  echo "[ERROR] Invalid mode: '$MODE'. Use 'server', 'xfce', or 'lxqt'."
  exit 1
fi

ROOTFS_URL="https://download.opensuse.org/distribution/openSUSE-current/appliances/opensuse-leap-image.aarch64-networkd.tar.xz"
OUT_IMG="openSUSE-Leap16-${MODE^^}-Amlogic-$(date +%Y%m%d).img"
EXTRA_MB=$([[ "$MODE" == "server" ]] && echo 2200 || echo 4400)

init_builder "$BASE_IMG" "$OUT_IMG" "$ROOTFS_URL" "$EXTRA_MB" "$LOCAL_ROOTFS"
prepare_rootfs_and_image
run_in_chroot "$CHROOT_DIR/provision.sh" DISTRO=leap "MODE=${MODE}" HOSTNAME_VALUE=opensuse-leap
