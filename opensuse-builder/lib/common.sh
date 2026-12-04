#!/usr/bin/env bash
set -euo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHROOT_DIR="$(cd "$LIB_DIR/../chroot" && pwd)"

init_builder() {
  BASE_IMG="${1:?Provide path to base Armbian image (.img)}"
  OUT_IMG="${2:?Output image filename not specified}"
  ROOTFS_URL="${3:?openSUSE rootfs URL(s) not specified}"   # space-separated list, tried in order
  EXTRA_MB="${4:-2000}"
  LOCAL_ROOTFS="${5:-}"
  ROOT_PASS="${ROOT_PASS:-opensuse}"

  if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Please run this script with sudo / root."
    exit 1
  fi

  WORK="$(mktemp -d /tmp/opensuse-aml.XXXXXX)"
  MNT_ROOT="$WORK/root"
  MNT_BOOT="$WORK/boot"
  LOOP=""

  cleanup() {
    set +e
    for d in dev/pts dev proc sys; do
      mountpoint -q "$MNT_ROOT/$d" && umount -lf "$MNT_ROOT/$d" 2>/dev/null
    done
    mountpoint -q "$MNT_BOOT" && umount -lf "$MNT_BOOT" 2>/dev/null
    mountpoint -q "$MNT_ROOT" && umount -lf "$MNT_ROOT" 2>/dev/null
    [[ -n "$LOOP" ]] && losetup -d "$LOOP" 2>/dev/null
    rm -rf "$WORK"
  }
  trap cleanup EXIT
}

download_rootfs() {
  local url
  for url in $ROOTFS_URL; do
    echo "Trying rootfs: $url"
    if wget --tries=3 --timeout=60 -q --show-progress -O "$ROOTFS_TAR" "$url"; then
      return 0
    fi
    echo "[WARN] Download failed: $url"
  done
  echo "[ERROR] Could not download an openSUSE rootfs from any of: $ROOTFS_URL"
  return 1
}

# Make the BOOTFS boot arguments match the new ext4 root filesystem.
patch_boot_partition() {
  mkdir -p "$MNT_BOOT"
  mount "${LOOP}p1" "$MNT_BOOT"
  local f patched=0
  for f in "$MNT_BOOT/uEnv.txt" "$MNT_BOOT/extlinux/extlinux.conf"; do
    [[ -f "$f" ]] || continue
    sed -i -E \
      -e 's/rootfstype=[^[:space:]]+/rootfstype=ext4/g' \
      -e 's/[[:space:]]+rootflags=[^[:space:]]+//g' \
      -e "s/root=UUID=[^[:space:]]+/root=UUID=${ROOT_UUID}/g" \
      "$f"
    echo "  patched $(basename "$f") (root=UUID=${ROOT_UUID})"
    patched=1
  done
  if [[ "$patched" -eq 0 ]]; then
    echo "[WARN] No uEnv.txt/extlinux.conf found on BOOTFS; boot args were left unchanged."
  fi
  sync
  umount "$MNT_BOOT"
}

prepare_rootfs_and_image() {
  echo "[1/6] Preparing openSUSE ARM64 rootfs archive..."
  if [[ -n "$LOCAL_ROOTFS" ]]; then
    ROOTFS_TAR="$LOCAL_ROOTFS"
  else
    ROOTFS_TAR="$WORK/rootfs.tar.xz"
    download_rootfs
  fi

  echo "[2/6] Cloning base image & expanding root partition (+${EXTRA_MB}MB)..."
  cp --sparse=auto "$BASE_IMG" "$OUT_IMG"
  # The workflow sets this so the multi-GB base image does not sit next to the
  # clone during the build (GitHub runners have limited disk space).
  if [[ "${REMOVE_BASE_AFTER_COPY:-0}" == "1" && "$BASE_IMG" != "$OUT_IMG" ]]; then
    rm -f -- "$BASE_IMG"
  fi
  truncate -s "+${EXTRA_MB}M" "$OUT_IMG"
  parted -s "$OUT_IMG" resizepart 2 100%

  LOOP="$(losetup -P --find --show "$OUT_IMG")"
  partprobe "$LOOP" 2>/dev/null || true
  udevadm settle 2>/dev/null || sleep 2

  # Partition device nodes can take a moment to appear on busy CI runners.
  local try
  for try in $(seq 1 20); do
    BOOT_UUID="$(blkid -s UUID -o value "${LOOP}p1" || true)"
    BOOT_TYPE="$(blkid -s TYPE -o value "${LOOP}p1" || true)"
    ROOT_UUID="$(blkid -s UUID -o value "${LOOP}p2" || true)"
    [[ -n "$BOOT_UUID" && -n "$BOOT_TYPE" && -n "$ROOT_UUID" ]] && break
    sleep 1
  done
  if [[ -z "$BOOT_UUID" || -z "$ROOT_UUID" || -z "$BOOT_TYPE" ]]; then
    echo "[ERROR] Could not read partition UUIDs. Is the base image an OPHUB image with BOOT/ROOTFS partitions?"
    ls -l "${LOOP}"* 2>/dev/null || true
    exit 1
  fi

  echo "[3/6] Backing up Amlogic kernel modules & firmware..."
  mkdir -p "$MNT_ROOT" "$WORK/backup/modules" "$WORK/backup/firmware"
  mount "${LOOP}p2" "$MNT_ROOT"

  # Use `cp -a` (never `-L`): OPHUB images ship dangling symlinks such as
  # /usr/lib/modules/<ver>/build -> /usr/src/linux-headers-<ver> and firmware
  # alias links. Dereferencing them aborts the copy with "cannot stat .../build".
  for mdir in "$MNT_ROOT/usr/lib/modules" "$MNT_ROOT/lib/modules"; do
    if [[ -d "$mdir" && ! -L "$(dirname "$mdir")" ]]; then
      cp -a "$mdir/." "$WORK/backup/modules/"
    fi
  done
  for fdir in "$MNT_ROOT/usr/lib/firmware" "$MNT_ROOT/lib/firmware"; do
    if [[ -d "$fdir" && ! -L "$(dirname "$fdir")" ]]; then
      cp -a "$fdir/." "$WORK/backup/firmware/"
    fi
  done
  sync
  umount "$MNT_ROOT"

  echo "[4/6] Formatting root partition as ext4 (preserving UUID: $ROOT_UUID)..."
  mkfs.ext4 -q -F -U "$ROOT_UUID" -L "ROOTFS" "${LOOP}p2"
  mount "${LOOP}p2" "$MNT_ROOT"

  echo "[5/6] Extracting openSUSE & injecting STB hardware stack..."
  tar --numeric-owner --xattrs --xattrs-include='*' -xpf "$ROOTFS_TAR" -C "$MNT_ROOT"

  local lib_dir="$MNT_ROOT/usr/lib"
  if [[ ! -L "$MNT_ROOT/lib" ]]; then lib_dir="$MNT_ROOT/lib"; fi
  mkdir -p "$lib_dir/modules" "$lib_dir/firmware" "$MNT_ROOT/boot"

  cp -a "$WORK/backup/modules/." "$lib_dir/modules/" 2>/dev/null || true
  cp -a "$WORK/backup/firmware/." "$lib_dir/firmware/" 2>/dev/null || true

  cat <<EOF > "$MNT_ROOT/etc/fstab"
UUID=${ROOT_UUID}  /      ext4       defaults,noatime,commit=600  0 1
UUID=${BOOT_UUID}  /boot  ${BOOT_TYPE}  defaults,noatime          0 2
EOF

  patch_boot_partition
}

# Usage: run_in_chroot <provision-script> [VAR=value ...]
run_in_chroot() {
  local script_file="$1"; shift
  echo "[6/6] Running system provisioning inside ARM64 chroot..."

  HOST_ARCH="$(uname -m)"
  if [[ "$HOST_ARCH" != "aarch64" ]]; then
    if [[ ! -x /usr/bin/qemu-aarch64-static ]]; then
      echo "[ERROR] /usr/bin/qemu-aarch64-static is missing. Install the qemu-user-static package."
      exit 1
    fi
    install -m 0755 /usr/bin/qemu-aarch64-static "$MNT_ROOT/usr/bin/qemu-aarch64-static"
  fi

  local resolv_src="/etc/resolv.conf"
  if [[ -s /run/systemd/resolve/resolv.conf ]]; then
    resolv_src="/run/systemd/resolve/resolv.conf"
  fi
  if [[ ! -s "$resolv_src" ]]; then
    echo "[ERROR] Host $resolv_src is empty; cannot configure DNS inside the chroot."
    exit 1
  fi
  mkdir -p "$MNT_ROOT/etc"
  if [[ -e "$MNT_ROOT/etc/resolv.conf" || -L "$MNT_ROOT/etc/resolv.conf" ]]; then
    cp -P "$MNT_ROOT/etc/resolv.conf" "$WORK/resolv.conf.orig"
  fi
  rm -f "$MNT_ROOT/etc/resolv.conf"
  cp "$resolv_src" "$MNT_ROOT/etc/resolv.conf"

  mkdir -p "$MNT_ROOT/tmp" "$MNT_ROOT/dev/pts" "$MNT_ROOT/proc" "$MNT_ROOT/sys"
  install -m 0755 "$script_file" "$MNT_ROOT/tmp/provision.sh"

  mount --bind /dev "$MNT_ROOT/dev"
  mount --bind /dev/pts "$MNT_ROOT/dev/pts"
  mount -t proc proc "$MNT_ROOT/proc"
  mount -t sysfs sys "$MNT_ROOT/sys"

  chroot "$MNT_ROOT" /usr/bin/env "ROOT_PASS=${ROOT_PASS}" "$@" /bin/bash /tmp/provision.sh

  sync
  for d in dev/pts dev proc sys; do
    umount -lf "$MNT_ROOT/$d" 2>/dev/null || true
  done

  rm -f "$MNT_ROOT/tmp/provision.sh"
  if [[ "$HOST_ARCH" != "aarch64" ]]; then rm -f "$MNT_ROOT/usr/bin/qemu-aarch64-static"; fi

  rm -f "$MNT_ROOT/etc/resolv.conf"
  if [[ -e "$WORK/resolv.conf.orig" || -L "$WORK/resolv.conf.orig" ]]; then
    cp -P "$WORK/resolv.conf.orig" "$MNT_ROOT/etc/resolv.conf"
  fi

  sync
  echo "[DONE] Image ready: $OUT_IMG"
}
