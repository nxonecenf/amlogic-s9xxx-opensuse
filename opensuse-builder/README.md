# opensuse-builder

Scripts that turn an **OPHUB Armbian** base image into an **openSUSE ARM64** image for Amlogic set-top boxes.

```
opensuse-builder/
├── lib/common.sh            # loop mount, rootfs swap, fstab, boot args, chroot runner
├── chroot/provision.sh      # runs inside the ARM64 chroot (packages, services, desktop, ZRAM)
└── scripts/                 # build-opensuse-{jeos,leap,tumbleweed}.sh entry points
```

## How it works

1. The OPHUB image provides `BOOTFS` (kernel, DTBs, `u-boot-*`), kernel modules and firmware.
2. The `ROOTFS` partition is reformatted as ext4 (same UUID) and an openSUSE ARM64 rootfs is extracted into it.
3. Modules and firmware are copied back, `fstab` is rewritten, and `uEnv.txt` is patched for `rootfstype=ext4`.
4. `provision.sh` runs under QEMU to install packages and enable services.

Only one **Universal** image is produced per run. Pick your SoC bootloader and DTB after flashing.

## First boot configuration (Universal image)

On the `BOOTFS` partition:

1. Copy the matching `u-boot-*` file over `u-boot.ext` (see the table in the top-level README).
2. Edit `uEnv.txt` so exactly one `FDT=` line is active and points to your board's `.dtb` under `/dtb/amlogic/`.

## Build locally

```bash
sudo apt install -y wget xz-utils parted dosfstools e2fsprogs qemu-user-static binfmt-support rsync
chmod +x opensuse-builder/lib/*.sh opensuse-builder/scripts/*.sh opensuse-builder/chroot/*.sh
export ROOT_PASS='change-me'
sudo -E ./opensuse-builder/scripts/build-opensuse-leap.sh base-armbian.img xfce
```

An optional last argument accepts a local rootfs `.tar.xz` instead of downloading one.

Set `REMOVE_BASE_AFTER_COPY=1` to delete the input image as soon as it has been
cloned (useful in CI to keep disk usage down).

## Notes

- Optional packages that do not exist on a given openSUSE release are skipped with a `[provision] WARN` line instead of failing the build. If a desktop pattern is missing, a minimal set of desktop packages is installed instead.
- `kernel-*`, `u-boot-*` and `grub2*` are locked so the OPHUB boot chain is never replaced.
- Kernel modules and firmware are copied with `cp -a`, so dangling symlinks in the OPHUB image (for example `modules/<ver>/build` pointing at absent kernel headers) do not abort the build.
- The GitHub workflow saves the complete build output to `build.log` and uploads it as the `build-log-<variant>` artifact, including on failure.
