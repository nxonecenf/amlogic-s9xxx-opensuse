#!/usr/bin/env bash
set -euo pipefail

init_builder() {
  BASE_IMG="${1:?Provide path to base Armbian image (.img)}"
  OUT_IMG="${2:?Output image filename not specified}"
  ROOTFS_URL="${3:?openSUSE rootfs URL not specified}"
  EXTRA_MB="${4:-2000}"
  LOCAL_ROOTFS="${5:-}"
  ROOT_PASS="${ROOT_PASS:-opensuse}"

  if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Please run this script with sudo / root."
    exit 1
  fi

  WORK="$(mktemp -d /tmp/opensuse-aml.XXXXXX)"
  MNT_ROOT="$WORK/root"
  LOOP=""

  cleanup() {
    set +e
    for d in dev/pts dev proc sys; do
      mountpoint -q "$MNT_ROOT/$d" && umount -lf "$MNT_ROOT/$d" 2>/dev/null
    done
    mountpoint -q "$MNT_ROOT" && umount -lf "$MNT_ROOT" 2>/dev/null
    [[ -n "$LOOP" ]] && losetup -d "$LOOP" 2>/dev/null
    rm -rf "$WORK"
  }
  trap cleanup EXIT
}

prepare_rootfs_and_image() {
  echo "[1/6] Preparing openSUSE ARM64 rootfs archive..."
  if [[ -n "$LOCAL_ROOTFS" ]]; then
    ROOTFS_TAR="$LOCAL_ROOTFS"
  else
    ROOTFS_TAR="$WORK/rootfs.tar.xz"
    wget -q --show-progress -O "$ROOTFS_TAR" "$ROOTFS_URL"
  fi

  echo "[2/6] Cloning base image & expanding root partition (+${EXTRA_MB}MB)..."
  cp --sparse=auto "$BASE_IMG" "$OUT_IMG"
  truncate -s "+${EXTRA_MB}M" "$OUT_IMG"
  parted -s "$OUT_IMG" resizepart 2 100%

  LOOP="$(losetup -P --find --show "$OUT_IMG")"
  partprobe "$LOOP" 2>/dev/null || true
  udevadm settle 2>/dev/null || sleep 2

  BOOT_UUID="$(blkid -s UUID -o value "${LOOP}p1")"
  BOOT_TYPE="$(blkid -s TYPE -o value "${LOOP}p1")"
  ROOT_UUID="$(blkid -s UUID -o value "${LOOP}p2")"

  echo "[3/6] Backing up Amlogic kernel modules & firmware..."
  mkdir -p "$MNT_ROOT" "$WORK/backup/modules" "$WORK/backup/firmware"
  mount "${LOOP}p2" "$MNT_ROOT"

  for mdir in "$MNT_ROOT/usr/lib/modules" "$MNT_ROOT/lib/modules"; do
    if [[ -d "$mdir" && ! -L "$(dirname "$mdir")" ]]; then
      cp -aL "$mdir/." "$WORK/backup/modules/"
    fi
  done
  for fdir in "$MNT_ROOT/usr/lib/firmware" "$MNT_ROOT/lib/firmware"; do
    if [[ -d "$fdir" && ! -L "$(dirname "$fdir")" ]]; then
      cp -aL "$fdir/." "$WORK/backup/firmware/"
    fi
  done
  umount "$MNT_ROOT"

  echo "[4/6] Formatting root partition as ext4 (preserving UUID: $ROOT_UUID)..."
  mkfs.ext4 -q -F -U "$ROOT_UUID" -L "ROOTFS" "${LOOP}p2"
  mount "${LOOP}p2" "$MNT_ROOT"

  echo "[5/6] Extracting openSUSE & injecting STB hardware stack..."
  tar --numeric-owner -xpf "$ROOTFS_TAR" -C "$MNT_ROOT"

  local lib_dir="$MNT_ROOT/usr/lib"
  [[ ! -L "$MNT_ROOT/lib" ]] && lib_dir="$MNT_ROOT/lib"
  mkdir -p "$lib_dir/modules" "$lib_dir/firmware" "$MNT_ROOT/boot"

  cp -a "$WORK/backup/modules/." "$lib_dir/modules/" 2>/dev/null || true
  cp -a "$WORK/backup/firmware/." "$lib_dir/firmware/" 2>/dev/null || true

  cat <<EOF > "$MNT_ROOT/etc/fstab"
UUID=${ROOT_UUID}  /      ext4       defaults,noatime,commit=600  0 1
UUID=${BOOT_UUID}  /boot  ${BOOT_TYPE}  defaults,noatime          0 2
EOF
}

run_in_chroot() {
  local chroot_script="$1"
  echo "[6/6] Running system provisioning inside ARM64 chroot..."

  HOST_ARCH="$(uname -m)"
  if [[ "$HOST_ARCH" != "aarch64" ]]; then
    cp /usr/bin/qemu-aarch64-static "$MNT_ROOT/usr/bin/"
  fi

  if [[ -e "$MNT_ROOT/etc/resolv.conf" || -L "$MNT_ROOT/etc/resolv.conf" ]]; then
    cp -P "$MNT_ROOT/etc/resolv.conf" "$WORK/resolv.conf.orig"
  fi
  rm -f "$MNT_ROOT/etc/resolv.conf"
  cp /etc/resolv.conf "$MNT_ROOT/etc/resolv.conf"

  mount --bind /dev "$MNT_ROOT/dev"
  mount --bind /dev/pts "$MNT_ROOT/dev/pts"
  mount -t proc proc "$MNT_ROOT/proc"
  mount -t sysfs sys "$MNT_ROOT/sys"

  chroot "$MNT_ROOT" /bin/bash -euo pipefail -c "$chroot_script"

  for d in dev/pts dev proc sys; do
    umount -lf "$MNT_ROOT/$d" 2>/dev/null || true
  done

  [[ "$HOST_ARCH" != "aarch64" ]] && rm -f "$MNT_ROOT/usr/bin/qemu-aarch64-static"

  rm -f "$MNT_ROOT/etc/resolv.conf"
  if [[ -e "$WORK/resolv.conf.orig" || -L "$WORK/resolv.conf.orig" ]]; then
    cp -P "$WORK/resolv.conf.orig" "$MNT_ROOT/etc/resolv.conf"
  fi

  sync
  echo "[DONE] Image ready: $OUT_IMG"
}
