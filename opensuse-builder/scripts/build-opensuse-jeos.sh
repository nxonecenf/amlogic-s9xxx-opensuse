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
run_in_chroot "$CHROOT_DIR/provision.sh" DISTRO=jeos MODE=server HOSTNAME_VALUE=opensuse-jeos
