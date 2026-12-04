![Amlogic S9XXX openSUSE Banner](assets/banner.jpg)
# openSUSE ARM64 All-in-One for Amlogic TV Boxes

This repository provides automated builders for creating **openSUSE ARM64 All-in-One** images compatible with a wide range of Amlogic-based TV boxes and set-top boxes (S905, S905X, S905W, S905L/L3A, S905X2, S905X3, S912, S922X, and more). A single **Universal** image includes the complete set of Amlogic bootloaders and Device Tree Blobs (DTBs), requiring only a quick configuration edit in the boot partition before first boot.

## Architecture: How `BOOTFS` and `ROOTFS` Are Combined

Rather than compiling a custom bootloader or kernel from scratch, this project uses a hybrid rootfs-swap approach combining hardware support from **[ophub/amlogic-s9xxx-armbian](https://github.com/ophub/amlogic-s9xxx-armbian)** with an unmodified upstream **openSUSE ARM64** userspace:

* **`BOOTFS` & Hardware Stack (from OPHUB):** Provides the Amlogic multiboot scripts, `u-boot.ext` bootloader binaries, patched mainline Linux kernel, Device Tree Blobs (`dtb/amlogic/`), kernel modules, and Wi-Fi/Bluetooth firmware.
* **`ROOTFS` Operating System (from openSUSE):** Provides a clean, upstream openSUSE ARM64 system (JeOS, Leap 16.1, or Tumbleweed) powered by `systemd` and `zypper`.

This separation ensures reliable hardware compatibility across Amlogic boards while preserving a pure openSUSE package ecosystem.

---

## Available OS Variants

| Variant | Local Build Command | Environment & Network | Recommended Use Case |
| :--- | :--- | :--- | :--- |
| **JeOS** | `build-opensuse-jeos.sh <base.img>` | CLI (`systemd-networkd`) | 1 GB RAM boxes, headless servers, Docker |
| **Leap 16.1 Server** | `build-opensuse-leap.sh <base.img> server` | CLI (`NetworkManager`) | 24/7 home servers requiring long-term stability |
| **Leap 16.1 Desktop** | `build-opensuse-leap.sh <base.img> xfce\|lxqt` | XFCE / LXQt + Mesa + ZRAM | Stable desktop environment over HDMI |
| **Tumbleweed Server** | `build-opensuse-tumbleweed.sh <base.img> server` | CLI (`NetworkManager`) | Rolling release with the latest server packages |
| **Tumbleweed Desktop** | `build-opensuse-tumbleweed.sh <base.img> xfce\|lxqt` | XFCE / LXQt + Mesa + ZRAM | Rolling release desktop with ZRAM swap |

---

## Installation & Board Configuration (Universal Image)

1. **Flash the Image:**
   Decompress the `.img.xz` archive and write it to a MicroSD card or USB drive using **Rufus**, **BalenaEtcher**, or `dd`.
2. **Open the `BOOTFS` Partition:**
   Mount or open the first partition (`BOOTFS`, formatted as FAT32) on your PC.
3. **Select the Matching `u-boot.ext` for Your SoC:**
   Locate the bundled `u-boot-*` backup file in `BOOTFS`, copy it, and rename it to **`u-boot.ext`** (overwriting the existing file):

   | Amlogic SoC Family | Source File in `BOOTFS` | Rename To |
   | :--- | :--- | :--- |
   | **S905** (GXBB) | `u-boot-s905.bin` (or `u-boot-s905`) | `u-boot.ext` |
   | **S905X, S905W, S905L, S905D, S912** (GXL/GXM) | `u-boot-s905x-s912.bin` (or `u-boot-s905x-s912`) | `u-boot.ext` |
   | **S905X2, S905Y2, S905L3A, S905X3, S922X, A311D** (G12A/G12B/SM1) | `u-boot-s905x2-s922.bin` (or `u-boot-s905x2-s922`) | `u-boot.ext` |

4. **Set the Device Tree (`FDT=`) in `uEnv.txt`:**
   Open `uEnv.txt` in a plain-text editor, ensure only **one** `FDT=` line is active (uncommented), and point it to the `.dtb` matching your board:

   | Device / Board Model | SoC | `FDT=` Entry in `uEnv.txt` | Fallback DTB |
   | :--- | :--- | :--- | :--- |
   | **ZTE B860H v1 / v2.1** | S905X | `FDT=/dtb/amlogic/meson-gxl-s905x-b860h.dtb` | `meson-gxl-s905x-p212.dtb` |
   | **ZTE B860H v5.0** | S905X2 | `FDT=/dtb/amlogic/meson-g12a-b860h-v5.dtb` | `meson-g12a-u200.dtb` |
   | **Fiberhome HG680-P** | S905X | `FDT=/dtb/amlogic/meson-gxl-s905x-hg680p.dtb` | `meson-gxl-s905x-p212.dtb` |
   | **Fiberhome HG680-FJ / E900V22C** | S905L3A | `FDT=/dtb/amlogic/meson-g12a-s905l3a-e900v22c.dtb` | `meson-g12a-u200.dtb` |
   | **Akari AX512** | S905L3A | `FDT=/dtb/amlogic/meson-g12a-s905l3a-e905l3a.dtb` | `meson-g12a-s905l3a-e900v22c.dtb` |
   | **X96 Mini / Tanix TX3 Mini** | S905W | `FDT=/dtb/amlogic/meson-gxl-s905w-p281.dtb` | `meson-gxl-s905w-tx3-mini.dtb` |
   | **X96 Max Plus / H96 Max X3** | S905X3 | `FDT=/dtb/amlogic/meson-sm1-s905x3-x96-max-plus.dtb` | `meson-sm1-sei610.dtb` |
   | **Tanix TX6 / Beelink GT1** | S912 | `FDT=/dtb/amlogic/meson-gxm-q200.dtb` | `meson-gxm-q201.dtb` |

> **Note:** Releases contain a single Universal image per variant. There are no per-SoC or per-DTB archives, so steps 3 and 4 are always required.

---

## HDMI Display & Audio Notes

* **Open-Source GPU Acceleration:** Desktop builds (`xfce` / `lxqt`) use Xorg `modesetting` with **Mesa (`Mesa-dri`)** backed by the mainline `lima` (Mali-450) and `panfrost` (Mali-T820/G31/G52) kernel drivers. Desktop compositing runs on the GPU, while hardware video decoding (VPU) in web browsers still falls back to software decoding.
* **No Signal / EDID Resolution Issues:** If the screen stays black on certain TVs or HDMI-to-VGA adapters while the system is reachable over SSH, force a standard output mode by appending the following parameter to the `APPEND=` line in `uEnv.txt`:
  ```ini
  video=HDMI-A-1:1280x720@60D
  ```
* **Enabling HDMI Audio (Desktop Variants):**
  Install PipeWire and reboot:
  ```bash
  sudo zypper install --no-recommends pipewire pipewire-pulseaudio wireplumber alsa-ucm-conf
  sudo reboot
  ```
  If audio remains muted, run `alsamixer`, press `F6` to select the Amlogic sound card, and press **`M`** on `TOHDMITX` or `AIU` to unmute the output channel.

---

## Post-Boot Setup

1. **Initial Login:**
   Log in via SSH or local console using `root` and the default password `opensuse` (or the custom password set during the GitHub Actions run). Change it immediately with `passwd`.
2. **Expand the Root Filesystem:**
   Resize the second partition to utilize the full capacity of your storage medium:
   ```bash
   parted -s /dev/mmcblk1 resizepart 2 100% && resize2fs /dev/mmcblk1p2
   ```
   *(Adjust `/dev/mmcblk1` if your storage device appears under a different node in `lsblk`).*
3. **Verify GPU Acceleration & ZRAM (Desktop Variants):**
   A `zram-swap.service` unit automatically allocates 75% of physical RAM as `zstd`-compressed swap to prevent out-of-memory freezes on 1–2 GB devices. Verify both features with:
   ```bash
   glxinfo -B | grep "OpenGL renderer"
   swapon --show
   ```
4. **System Updates:**
   Kernel and bootloader packages (`kernel-*`, `u-boot-*`, `grub2*`) are locked via `zypper addlock` to protect the Amlogic boot chain:
   * **JeOS & Leap 16.1:** `sudo zypper up`
   * **Tumbleweed:** `sudo zypper dup`

---

## Building Images Yourself

### Via GitHub Actions
1. Navigate to the **Actions** tab in your forked repository.
2. Select **Build openSUSE ARM for Amlogic STB** and click **Run workflow**.
3. Choose the openSUSE variant, the OPHUB kernel branch and the root password. The workflow publishes one Universal image per run.

### Keeping the Fork in Sync
The **Sync Upstream OPHUB** workflow merges `ophub/amlogic-s9xxx-armbian` daily and never overwrites this fork's own files. Upstream changes under `.github/workflows` are only merged when a personal access token with the `workflow` scope is stored in the `UPSTREAM_SYNC_TOKEN` repository secret.

This repository is a fork of another fork. GitHub's own **Sync fork** button (and the `merge-upstream` API) only follows the *immediate parent*, which can lag behind OPHUB. The workflow therefore reads the fork's `source` repository and merges OPHUB directly; you can also pass `upstream_repo` / `upstream_branch` when running it manually.

### Locally on Linux (Debian / Ubuntu)
```bash
sudo apt update && sudo apt install -y \
  wget xz-utils parted dosfstools e2fsprogs qemu-user-static binfmt-support rsync

chmod +x opensuse-builder/lib/*.sh opensuse-builder/scripts/*.sh opensuse-builder/chroot/*.sh
sudo -E ./opensuse-builder/scripts/build-opensuse-jeos.sh Armbian_ophub_base.img
```

See [`opensuse-builder/README.md`](opensuse-builder/README.md) for details.
