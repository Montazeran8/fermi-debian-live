#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_ROOT="${RUNNER_TEMP:-/tmp}/fermi-debian-live-custom"
BUILD_DIR="$BUILD_ROOT/config"
LOG_FILE="$BUILD_ROOT/build.log"
MANIFEST="$BUILD_ROOT/manifest.txt"
KERNEL_RELEASE='7.3.8+deb13-amd64'

mkdir -p "$BUILD_ROOT"
: > "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

on_error() {
    local status=$?
    echo
    echo "ERROR: Debian 13 Fermi custom Live build failed (exit=$status)."
    echo "Build directory: $BUILD_DIR"
    echo "Log file: $LOG_FILE"
    echo 'Last 120 log lines:'
    tail -n 120 "$LOG_FILE" || true

    if [[ -d "$BUILD_DIR/chroot" ]]; then
        echo
        echo '========== KERNELS IN CHROOT =========='
        sudo chroot "$BUILD_DIR/chroot" sh -c \
            'find /boot -maxdepth 1 -type f \( -name "vmlinuz-*" -o -name "initrd.img-*" \) -printf "%f\n" | sort -V' || true
        echo
        echo '========== PINNED BACKPORT PACKAGE CANDIDATES =========='
        sudo chroot "$BUILD_DIR/chroot" apt-cache policy \
            linux-image-7.3.8+deb13-amd64 \
            linux-modules-7.3.8+deb13-amd64 \
            linux-headers-7.3.8+deb13-amd64 || true
        echo
        echo '========== INSTALLED KERNEL PACKAGES =========='
        sudo chroot "$BUILD_DIR/chroot" dpkg-query -W \
            -f='${db:Status-Status} ${binary:Package} ${Version}\n' \
            'linux-image-*' 'linux-modules-*' 'linux-headers-*' 2>/dev/null || true
        echo
        echo '========== DKMS STATUS =========='
        sudo chroot "$BUILD_DIR/chroot" dkms status || true
        echo
        echo '========== NOUVEAU MODULE PATH =========='
        sudo chroot "$BUILD_DIR/chroot" modinfo -k "$KERNEL_RELEASE" -n nouveau || true
        echo
        echo '========== NVK LIBRARY =========='
        sudo chroot "$BUILD_DIR/chroot" sh -c \
            'ls -lh /usr/lib/x86_64-linux-gnu/libvulkan_nouveau.so /usr/share/vulkan/icd.d/nouveau_icd.json 2>&1' || true
    fi
    exit "$status"
}
trap on_error ERR

printf '%s\n' '========== RUNNER =========='
date -u '+UTC: %Y-%m-%d %H:%M:%S'
uname -a
nproc
free -h
df -h "$RUNNER_TEMP" 2>/dev/null || df -h /

command -v sudo >/dev/null 2>&1 || { echo 'ERROR: sudo is required.'; exit 1; }
sudo -n true

printf '\n%s\n' '========== INSTALL LIVE-BUILD HOST TOOLS =========='
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    live-build debootstrap xorriso squashfs-tools isolinux syslinux-common \
    syslinux-utils syslinux grub-pc-bin grub-efi-amd64-bin mtools dosfstools \
    debian-archive-keyring ca-certificates cpio curl file rsync

[[ -s /usr/share/keyrings/debian-archive-keyring.gpg ]] || {
    echo 'ERROR: Debian archive keyring is missing.'; exit 1;
}

# Compatibility patch: Ubuntu 24.04 live-build uses the old Debian Contents URL.
LB_KERNEL_SCRIPT='/usr/lib/live/build/lb_chroot_linux-image'
sudo sed -i \
    -e 's|${LB_PARENT_DISTRIBUTION}/Contents-${LB_ARCHITECTURES}.gz|${LB_PARENT_DISTRIBUTION}/main/Contents-${LB_ARCHITECTURES}.gz|g' \
    -e 's|${LB_DISTRIBUTION}/Contents-${LB_ARCHITECTURES}.gz|${LB_DISTRIBUTION}/main/Contents-${LB_ARCHITECTURES}.gz|g' \
    "$LB_KERNEL_SCRIPT"
if grep -nE '\$\{LB_(PARENT_)?DISTRIBUTION\}/Contents-' "$LB_KERNEL_SCRIPT"; then
    echo 'ERROR: Contents URL patch was not applied.'; exit 1;
fi

# Compatibility patch: librsvg2-bin provides rsvg-convert, not the old rsvg binary.
LB_SYSLINUX_SCRIPT='/usr/lib/live/build/lb_binary_syslinux'
[[ -f "$LB_SYSLINUX_SCRIPT" ]] || { echo 'ERROR: live-build syslinux script not found.'; exit 1; }
sudo sed -i \
    -e 's|chroot/usr/bin/rsvg librsvg2-bin|chroot/usr/bin/rsvg-convert librsvg2-bin|g' \
    -e 's|/usr/bin/rsvg ]|/usr/bin/rsvg-convert ]|g' \
    -e 's|Echo_error "/usr/bin/rsvg - no such file"|Echo_error "/usr/bin/rsvg-convert - no such file"|g' \
    -e 's|Chroot chroot "rsvg --format png --height 480 --width 640 splash.svg splash.png"|Chroot chroot "rsvg-convert --format png --height 480 --width 640 splash.svg -o splash.png"|g' \
    -e 's|rsvg --format png --height 480 --width 640 "${_TARGET}/splash.svg" "${_TARGET}/splash.png"|rsvg-convert --format png --height 480 --width 640 "${_TARGET}/splash.svg" -o "${_TARGET}/splash.png"|g' \
    "$LB_SYSLINUX_SCRIPT"

printf '\n%s\n' '========== TOOL VERSIONS =========='
lb --version
debootstrap --version | head -n 1
xorriso -version | head -n 2
mksquashfs -version | head -n 1

printf '\n%s\n' '========== VERIFY RUNNER MOUNT CAPABILITIES =========='
test -c /dev/loop-control || { echo 'ERROR: /dev/loop-control is missing.'; exit 1; }
sudo losetup -f
MOUNT_TEST="$BUILD_ROOT/mount-test"
mkdir -p "$MOUNT_TEST/src" "$MOUNT_TEST/dst" "$MOUNT_TEST/proc"
printf 'bind-ok\n' > "$MOUNT_TEST/src/probe.txt"
sudo mount --bind "$MOUNT_TEST/src" "$MOUNT_TEST/dst"
cat "$MOUNT_TEST/dst/probe.txt"
sudo umount "$MOUNT_TEST/dst"
sudo mount -t proc proc "$MOUNT_TEST/proc"
sudo test -r "$MOUNT_TEST/proc/self/status"
sudo umount "$MOUNT_TEST/proc"
echo 'PASS: bind mount and proc mount work.'

printf '\n%s\n' '========== PREPARE CUSTOM DEBIAN 13 LIVE TREE =========='
rm -rf "$BUILD_DIR"
mkdir -p \
    "$BUILD_DIR/config/package-lists" \
    "$BUILD_DIR/config/hooks" \
    "$BUILD_DIR/config/packages.chroot" \
    "$BUILD_DIR/config/includes.chroot/etc/apt/sources.list.d" \
    "$BUILD_DIR/config/includes.chroot/etc/modprobe.d" \
    "$BUILD_DIR/config/includes.chroot/etc/modules-load.d" \
    "$BUILD_DIR/config/includes.chroot/etc/sudoers.d" \
    "$BUILD_DIR/config/includes.chroot/etc/skel/.config/i3" \
    "$BUILD_DIR/config/includes.chroot/etc/skel" \
    "$BUILD_DIR/config/includes.chroot/etc/profile.d" \
    "$BUILD_DIR/config/includes.chroot/opt/fermi/packages" \
    "$BUILD_DIR/config/includes.chroot/lib/firmware/nouveau" \
    "$BUILD_DIR/config/includes.chroot/usr/local/bin" \
    "$BUILD_DIR/config/bootloaders/isolinux"
cd "$BUILD_DIR"

cat > config/package-lists/00-fermi-live.list.chroot <<'PACKAGES'
live-boot
live-config
live-config-systemd
user-setup
systemd-sysv
linux-image-amd64
ca-certificates
curl
file
sudo
kmod
dkms
pciutils
usbutils
ntfs-3g
lm-sensors
procps
less
nano
xserver-xorg-core
xserver-xorg-input-libinput
xserver-xorg-video-nouveau
xserver-xorg-video-fbdev
xserver-xorg-video-vesa
xinit
xauth
xterm
x11-xserver-utils
xfonts-base
fonts-dejavu-core
dbus-x11
dbus-daemon
i3
i3status
i3lock
suckless-tools
libgl1-mesa-dri
libglx-mesa0
libegl-mesa0
libvulkan1
libxcb-keysyms1
vulkan-tools
syslinux-utils
PACKAGES

# The kernel and headers are selected in the chroot hook from Trixie Backports.
# Keep a temporary Backports source available before the legacy hook stage.
cat > config/includes.chroot/etc/apt/sources.list.d/fermi-extra.list <<'APT'
deb https://deb.debian.org/debian trixie-backports main contrib non-free non-free-firmware
deb https://security.debian.org/debian-security trixie-security main contrib non-free non-free-firmware
APT

# Conservative first boot: no Nouveau alias autoload and no modules-load request.
cat > config/includes.chroot/etc/modprobe.d/fermi-nouveau-safe.conf <<'MODPROBE'
blacklist nouveau
install nouveau /bin/false
options nouveau modeset=1 vblank_continuous=1 config=NvFermiMemReclock=false,NvFermiSynthClocks=false,NvDynClkGov=false
MODPROBE
ln -s /dev/null config/includes.chroot/etc/modules-load.d/nouveau.conf

# The live-config user is named 'fermi'; allow root-only driver loading without a password.
printf '%s\n' \
    'fermi ALL=(root) NOPASSWD: /usr/local/bin/fermi-load-driver, /usr/local/bin/fermi-install-firmware' \
    > config/includes.chroot/etc/sudoers.d/fermi-live
chmod 0440 config/includes.chroot/etc/sudoers.d/fermi-live

cat > config/includes.chroot/etc/skel/.xinitrc <<'XINIT'
#!/bin/sh
exec dbus-run-session i3
XINIT
chmod 0644 config/includes.chroot/etc/skel/.xinitrc

cat > config/includes.chroot/etc/skel/.config/i3/config <<'I3CONFIG'
set $mod Mod4
font pango:DejaVu Sans Mono 10

floating_modifier $mod

# Terminal and application launcher.
bindsym $mod+Return exec xterm
bindsym $mod+d exec dmenu_run

# Window and workspace controls.
bindsym $mod+Shift+q kill
bindsym $mod+f fullscreen toggle
bindsym $mod+Shift+r restart
bindsym $mod+Shift+e exec i3-msg exit
bindsym $mod+Left focus left
bindsym $mod+Down focus down
bindsym $mod+Up focus up
bindsym $mod+Right focus right
bindsym $mod+Shift+Left move left
bindsym $mod+Shift+Down move down
bindsym $mod+Shift+Up move up
bindsym $mod+Shift+Right move right

# Keep the status bar simple.
bar {
    status_command i3status
}
I3CONFIG
chmod 0644 config/includes.chroot/etc/skel/.config/i3/config

cat > config/includes.chroot/etc/profile.d/fermi-live.sh <<'PROFILE'
cat <<'HELP'
Fermi Debian 13 Live

1. Check the driver package and kernel:
   fermi-status
2. Mount the Windows D: partition and install local NVC1 firmware:
   sudo fermi-install-firmware /mnt/windows-data/Fermi-Live-Project/Repo/firmware/nouveau
3. Load the patched DKMS module deliberately:
   sudo fermi-load-driver
4. Watch temperature/fan/PWM (read-only):
   fermi-fan-watch
5. Only after fan behavior is acceptable, start i3:
   fermi-start-i3
6. Manual Vulkan checks inside i3:
   fermi-vkinfo
   fermi-vkcube
HELP
PROFILE
chmod 0644 config/includes.chroot/etc/profile.d/fermi-live.sh

cat > config/includes.chroot/usr/local/bin/fermi-status <<'STATUS'
#!/bin/sh
set -eu
echo '=== Kernel ==='
uname -a
echo
echo '=== NVIDIA device ==='
lspci -nnk -d 10de:0f02 || true
echo
echo '=== DKMS ==='
dkms status || true
echo
echo '=== Nouveau module resolution ==='
modinfo -n nouveau 2>/dev/null || true
lsmod | grep -E '^(nouveau|drm)' || true
echo
echo '=== NVC1 firmware ==='
for fw in nvc1_fuc409c nvc1_fuc409d nvc1_fuc41ac nvc1_fuc41ad; do
    if [ -s "/lib/firmware/nouveau/$fw" ]; then echo "OK: $fw"; else echo "MISSING: $fw"; fi
done
echo
echo '=== NVK ICD ==='
ls -lh /usr/lib/x86_64-linux-gnu/libvulkan_nouveau.so /usr/share/vulkan/icd.d/nouveau_icd.json 2>/dev/null || true
STATUS

cat > config/includes.chroot/usr/local/bin/fermi-install-firmware <<'FWINSTALL'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$(id -u)" -ne 0 ]]; then exec sudo -- "$0" "$@"; fi
if [[ $# -ne 1 || ! -d "$1" ]]; then
    echo 'Usage: sudo fermi-install-firmware /path/to/firmware/nouveau' >&2
    exit 2
fi
SOURCE_DIR=$(realpath -e -- "$1")
REQUIRED=(nvc1_fuc409c nvc1_fuc409d nvc1_fuc41ac nvc1_fuc41ad)
for fw in "${REQUIRED[@]}"; do
    if [[ ! -s "$SOURCE_DIR/$fw" ]]; then
        echo "ERROR: Missing or empty firmware file: $SOURCE_DIR/$fw" >&2
        exit 1
    fi
done
if [[ -f "$SOURCE_DIR/SHA256SUMS" ]]; then
    (cd "$SOURCE_DIR" && sha256sum --check SHA256SUMS)
else
    echo 'WARNING: No SHA256SUMS found; checking presence only.' >&2
fi
install -d -m 0755 /lib/firmware/nouveau
for fw in "${REQUIRED[@]}"; do
    install -m 0644 "$SOURCE_DIR/$fw" /lib/firmware/nouveau/
    echo "Installed: $fw"
done
echo 'PASS: all four GF108/NVC1 firmware files are installed locally.'
FWINSTALL

cat > config/includes.chroot/usr/local/bin/fermi-load-driver <<'LOAD'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$(id -u)" -ne 0 ]]; then exec sudo -- "$0" "$@"; fi
for fw in nvc1_fuc409c nvc1_fuc409d nvc1_fuc41ac nvc1_fuc41ad; do
    if [[ ! -s "/lib/firmware/nouveau/$fw" ]]; then
        echo "ERROR: Required GF108/NVC1 firmware is missing: $fw" >&2
        echo 'Mount the Windows D: volume and run fermi-install-firmware with the firmware/nouveau directory.' >&2
        exit 1
    fi
done
KVER=$(uname -r)
MODULE_PATH=$(modinfo -k "$KVER" -n nouveau 2>/dev/null || true)
if [[ -z "$MODULE_PATH" || "$MODULE_PATH" != */updates/dkms/* ]]; then
    echo "ERROR: The active kernel is not resolving the DKMS Nouveau module: ${MODULE_PATH:-not found}" >&2
    exit 1
fi
echo "Loading patched module: $MODULE_PATH"
modprobe --ignore-install nouveau
udevadm settle || true
sleep 2
echo 'Driver loaded. Check fan and temperature before starting X or Vulkan.'
LOAD

cat > config/includes.chroot/usr/local/bin/fermi-fan-watch <<'FAN'
#!/usr/bin/env bash
set -Eeuo pipefail
shopt -s nullglob
while true; do
    printf '\033[H\033[2J'
    date
    found=0
    for hw in /sys/class/hwmon/hwmon*; do
        [[ -d "$hw" ]] || continue
        name=$(cat "$hw/name" 2>/dev/null || basename "$hw")
        for f in "$hw"/temp*_input "$hw"/fan*_input "$hw"/pwm*; do
            [[ -r "$f" ]] || continue
            value=$(cat "$f" 2>/dev/null || echo unreadable)
            printf '%-24s %-18s %s\n' "$name" "$(basename "$f")" "$value"
            found=1
        done
    done
    if [[ "$found" -eq 0 ]]; then
        echo 'No hwmon temperature/fan/PWM readings are exposed.'
    fi
    echo
    echo 'Read-only monitor. No fan, PWM, clock or voltage controls are written.'
    echo 'Press Ctrl+C to stop.'
    sleep 2
done
FAN

cat > config/includes.chroot/usr/local/bin/fermi-start-i3 <<'I3'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ ! -d /sys/module/nouveau ]]; then
    echo 'ERROR: Nouveau is not loaded. Run: sudo fermi-load-driver' >&2
    exit 1
fi
if [[ -z "${DISPLAY:-}" ]]; then
    echo 'Before starting X: run fermi-fan-watch and confirm fan/temperature are normal.'
    read -r -p 'Type YES after checking the fan to start i3: ' answer
    [[ "$answer" == 'YES' ]] || { echo 'Cancelled.'; exit 1; }
    exec startx
fi
exec i3
I3

cat > config/includes.chroot/usr/local/bin/fermi-vkinfo <<'VKINFO'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ -d /sys/module/nouveau ]] || { echo 'Load Nouveau and check the fan first.' >&2; exit 1; }
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/nouveau_icd.json
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nouveau_icd.json
exec vulkaninfo --summary
VKINFO

cat > config/includes.chroot/usr/local/bin/fermi-vkcube <<'VKCUBE'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ -d /sys/module/nouveau ]] || { echo 'Load Nouveau and check the fan first.' >&2; exit 1; }
[[ -n "${DISPLAY:-}" ]] || { echo 'Run this inside the i3 X11 session.' >&2; exit 1; }
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/nouveau_icd.json
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nouveau_icd.json
exec vkcube --wsi xcb
VKCUBE

cat > config/includes.chroot/usr/local/bin/fermi-collect <<'COLLECT'
#!/usr/bin/env bash
set -Eeuo pipefail
OUT="${1:-/tmp/fermi-live-report-$(date +%Y%m%d-%H%M%S).txt}"
{
    echo 'Fermi Debian Live diagnostic report'
    date -Is
    echo; uname -a
    echo; lspci -nnk -d 10de:0f02 || true
    echo; dkms status || true
    echo; modinfo -n nouveau 2>/dev/null || true
    echo; lsmod | grep -E '^(nouveau|drm)' || true
    echo; for hw in /sys/class/hwmon/hwmon*; do
        [[ -d "$hw" ]] || continue
        echo "[$hw] $(cat "$hw/name" 2>/dev/null || true)"
        for f in "$hw"/temp*_input "$hw"/fan*_input "$hw"/pwm*; do
            [[ -r "$f" ]] && printf '%s=%s\n' "$(basename "$f")" "$(cat "$f" 2>/dev/null || true)"
        done
    done
    echo; for fw in nvc1_fuc409c nvc1_fuc409d nvc1_fuc41ac nvc1_fuc41ad; do
        if [[ -s "/lib/firmware/nouveau/$fw" ]]; then echo "FIRMWARE_OK=$fw"; else echo "FIRMWARE_MISSING=$fw"; fi
    done
    echo; ls -lh /usr/lib/x86_64-linux-gnu/libvulkan_nouveau.so /usr/share/vulkan/icd.d/nouveau_icd.json 2>&1 || true
    echo; journalctl -b -k --no-pager | tail -n 250 || true
} > "$OUT"
echo "Report written to $OUT"
COLLECT

chmod 0755 config/includes.chroot/usr/local/bin/fermi-status \
    config/includes.chroot/usr/local/bin/fermi-install-firmware \
    config/includes.chroot/usr/local/bin/fermi-load-driver \
    config/includes.chroot/usr/local/bin/fermi-fan-watch \
    config/includes.chroot/usr/local/bin/fermi-start-i3 \
    config/includes.chroot/usr/local/bin/fermi-vkinfo \
    config/includes.chroot/usr/local/bin/fermi-vkcube \
    config/includes.chroot/usr/local/bin/fermi-collect

printf '\n%s\n' '========== FETCH PINNED NOUVEAU DKMS DEB =========='
DKMS_URL='https://github.com/Twilight0/nouveau-dkms/releases/download/v3.1.1/nouveau-dkms_3.1.1-1_all.deb'
DKMS_SHA256='55ddbbf160b11deee3ce117f2c6ce8151fde36813e3b861745f8908c6f90a9bf'
DKMS_FILE='config/includes.chroot/opt/fermi/packages/nouveau-dkms_3.1.1-1_all.deb'
curl --fail --location --retry 3 --retry-delay 2 "$DKMS_URL" -o "$DKMS_FILE"
printf '%s  %s\n' "$DKMS_SHA256" "$DKMS_FILE" | sha256sum -c -

printf '\n%s\n' '========== GF108/NVC1 FIRMWARE HANDLING =========='
echo 'Proprietary NVC1 firmware is NOT embedded in this public-repository build.'
echo 'The Live system includes fermi-install-firmware for local post-boot installation.'

install -m 0755 "$REPO_ROOT/scripts/build-fermi-nvk.chroot" config/hooks/999-fermi-customize.chroot

# Create local ISOLINUX theme and its valid empty bootlogo CPIO archive.
[[ -d /usr/share/live/build/bootloaders/isolinux ]] || { echo 'ERROR: Default ISOLINUX theme missing.'; exit 1; }
cp -a /usr/share/live/build/bootloaders/isolinux/. config/bootloaders/isolinux/
printf '' | cpio -o -H newc > config/bootloaders/isolinux/bootlogo

# Legacy Syslinux paths expected by this Ubuntu live-build version.
mkdir -p config/includes.chroot/usr/lib/syslinux
[[ -s /usr/lib/ISOLINUX/isolinux.bin ]] || { echo 'ERROR: isolinux.bin missing.'; exit 1; }
[[ -s /usr/lib/syslinux/modules/bios/vesamenu.c32 ]] || { echo 'ERROR: vesamenu.c32 missing.'; exit 1; }
install -D -m 0644 /usr/lib/ISOLINUX/isolinux.bin config/includes.chroot/usr/lib/syslinux/isolinux.bin
install -D -m 0644 /usr/lib/syslinux/modules/bios/vesamenu.c32 config/includes.chroot/usr/lib/syslinux/vesamenu.c32

printf '\n%s\n' '========== CONFIGURE DEBIAN 13 FERMI LIVE =========='
sudo lb config \
    --mode debian \
    --distribution trixie \
    --architectures amd64 \
    --binary-images iso-hybrid \
    --archive-areas 'main contrib non-free non-free-firmware' \
    --security false \
    --initsystem systemd \
    --bootstrap-flavour minimal \
    --apt-recommends false \
    --debian-installer false \
    --syslinux-theme live-build \
    --bootappend-live 'boot=live components modprobe.blacklist=nouveau nocomponents=xinit,sudo hostname=fermi-live username=fermi user-default-groups=audio,cdrom,dip,floppy,video,plugdev,netdev,powerdev,scanner,bluetooth,render,systemd-journal,sudo'

printf '\n%s\n' '========== BUILD CUSTOM ISO =========='
sudo lb build

printf '\n%s\n' '========== VERIFY CUSTOMIZATION HOOK RESULTS =========='
for marker in \
    'PASS: target Nouveau module is built at ' \
    'PASS: patched Mesa NVK 26.3.2 installed' \
    'PASS: custom Fermi image customization completed.' \
    'PASS: temporary Mesa/Cargo build data removed from the final Live filesystem.'; do
    if ! grep -Fq "$marker" "$LOG_FILE"; then
        echo "ERROR: Required customization marker is missing: $marker"
        exit 1
    fi
done

echo 'PASS: kernel, DKMS, NVK patch build and cleanup stages were recorded.'

if ! grep -Eiq '^(Hit|Get):[0-9]+ https://security\.debian\.org/debian-security trixie-security InRelease' "$LOG_FILE"; then
    echo 'ERROR: Debian Trixie security InRelease was not successfully fetched.'
    exit 1
fi
echo 'PASS: Debian Trixie security InRelease was fetched successfully.'

printf '\n%s\n' '========== VERIFY FINAL CHROOT CONTENTS =========='
sudo chroot "$BUILD_DIR/chroot" dpkg-query -W \
    -f='${binary:Package} ${Version}\n' \
    'linux-image-7.3.8+deb13-amd64' \
    'linux-modules-7.3.8+deb13-amd64' \
    'linux-headers-7.3.8+deb13-amd64' \
    'nouveau-dkms' \
    'i3' \
    'xserver-xorg-core'
sudo chroot "$BUILD_DIR/chroot" test -s /usr/lib/x86_64-linux-gnu/libvulkan_nouveau.so
sudo chroot "$BUILD_DIR/chroot" test -s /usr/share/vulkan/icd.d/nouveau_icd.json
sudo chroot "$BUILD_DIR/chroot" test -s /lib/modules/7.3.8+deb13-amd64/updates/dkms/nouveau.ko || \
    sudo chroot "$BUILD_DIR/chroot" test -s /lib/modules/7.3.8+deb13-amd64/updates/dkms/nouveau.ko.xz || \
    sudo chroot "$BUILD_DIR/chroot" test -s /lib/modules/7.3.8+deb13-amd64/updates/dkms/nouveau.ko.zst
echo 'PASS: final chroot contains i3, pinned kernel, DKMS module and patched NVK ICD.'

printf '\n%s\n' '========== VERIFY CUSTOM ISO =========='
ISO_FILE=$(find "$BUILD_DIR" -maxdepth 1 -type f -name '*.iso' -print -quit)
[[ -n "$ISO_FILE" ]] || { echo 'ERROR: No ISO produced.'; exit 1; }
file "$ISO_FILE"
xorriso -indev "$ISO_FILE" -report_el_torito plain -toc
ISO_BYTES=$(stat -c '%s' "$ISO_FILE")
ISO_SHA256=$(sha256sum "$ISO_FILE" | awk '{print $1}')

{
    echo 'Result: SUCCESS'
    echo 'Distribution: Debian 13 Trixie'
    echo 'Desktop: Xorg + i3 (manual start; no display manager)'
    echo 'GPU target: NVIDIA GT 730 GF108 / PCI 10DE:0F02'
    echo "Kernel: $KERNEL_RELEASE"
    echo 'Nouveau DKMS: 3.1.1'
    echo 'NVK source: Mesa 26.3.2 + AliveOS patch queue v26.3.2-1 (22 patches)'
    echo 'GF108 firmware: proprietary NVC1 blobs are external; install from local Windows volume after boot'
    echo 'Boot safety: Nouveau alias load blocked; explicit manual DKMS load only'
    echo "ISO filename: $(basename "$ISO_FILE")"
    echo "ISO bytes: $ISO_BYTES"
    echo "ISO SHA256: $ISO_SHA256"
    echo "Build log: $LOG_FILE"
} | tee "$MANIFEST"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
        echo '## Debian 13 Fermi i3 Live Image'
        echo
        echo '- Result: **SUCCESS**'
        echo '- Desktop: Xorg + i3; console first, manual X start'
        echo '- GPU: NVIDIA GT 730 GF108 / 10DE:0F02'
        echo "- Kernel: \`$KERNEL_RELEASE\`"
        echo '- Nouveau DKMS: 3.1.1'
        echo '- GF108 firmware: external local files required; install with fermi-install-firmware before driver load'
        echo '- NVK: Mesa 26.3.2 + pinned Fermi patch queue (22 patches)'
        echo "- ISO: $(basename "$ISO_FILE")"
        echo "- Size: $ISO_BYTES bytes"
        echo "- SHA256: $ISO_SHA256"
    } >> "$GITHUB_STEP_SUMMARY"
fi

echo
echo 'SUCCESS: Debian 13 Fermi i3 custom Live ISO built and inspected.'
echo "ISO: $(basename "$ISO_FILE")"
echo "SHA256: $ISO_SHA256"
