#!/usr/bin/env bash
set -Eeuo pipefail

BUILD_ROOT="${RUNNER_TEMP:-/tmp}/fermi-livebuild-smoke"
BUILD_DIR="$BUILD_ROOT/config"
LOG_FILE="$BUILD_ROOT/build.log"
MANIFEST="$BUILD_ROOT/manifest.txt"

mkdir -p "$BUILD_ROOT"
: > "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

on_error() {
    local status=$?

    echo
    echo "ERROR: Debian Live smoke build failed (exit=$status)."
    echo "Build directory: $BUILD_DIR"
    echo "Log file: $LOG_FILE"
    echo "Last 100 log lines:"
    tail -n 100 "$LOG_FILE" || true

    echo
    echo "========== KERNEL FILE DIAGNOSTICS =========="

    for dir in "$BUILD_DIR/chroot/boot" "$BUILD_DIR/binary/live"; do
        echo
        echo "Directory: $dir"

        if [[ -d "$dir" ]]; then
            sudo find "$dir" -maxdepth 1 \
                \( -name 'vmlinuz*' -o -name 'initrd.img*' \) \
                -printf '%f\n' | sort -V || true
        else
            echo "Directory does not exist."
        fi
    done

    echo
    echo "========== LIVE-BUILD KERNEL CONFIG =========="
    grep -hE '^LB_LINUX_(FLAVOURS|PACKAGES)=' \
        "$BUILD_DIR/config/"{common,binary,chroot} 2>/dev/null || true

    if [[ -d "$BUILD_DIR/chroot" ]]; then
        echo
        echo "========== INSTALLED KERNEL PACKAGES =========="
        sudo chroot "$BUILD_DIR/chroot" \
            dpkg-query -W -f='${binary:Package} ${Version}\n' \
            'linux-image-*' 2>/dev/null || true

        echo
        echo "========== HELD PACKAGES =========="
        sudo chroot "$BUILD_DIR/chroot" apt-mark showhold 2>/dev/null || true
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

if ! command -v sudo >/dev/null 2>&1; then
    echo 'ERROR: sudo is required.'
    exit 1
fi
sudo -n true

printf '\n%s\n' '========== INSTALL BUILD TOOLS =========='
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    live-build \
    debootstrap \
    xorriso \
    squashfs-tools \
    isolinux \
    syslinux-common \
    syslinux-utils \
    grub-pc-bin \
    grub-efi-amd64-bin \
    mtools \
    dosfstools \
    debian-archive-keyring \
    ca-certificates

# Verify Debian archive signing keyring.
if [[ ! -s /usr/share/keyrings/debian-archive-keyring.gpg ]]; then
    echo "ERROR: Debian archive keyring is missing."
    exit 1
fi

echo "PASS: Debian archive keyring is available."

# Fix the outdated Contents index URL in Ubuntu live-build.
LB_KERNEL_SCRIPT="/usr/lib/live/build/lb_chroot_linux-image"

sudo sed -i \
    -e 's|${LB_PARENT_DISTRIBUTION}/Contents-${LB_ARCHITECTURES}.gz|${LB_PARENT_DISTRIBUTION}/main/Contents-${LB_ARCHITECTURES}.gz|g' \
    -e 's|${LB_DISTRIBUTION}/Contents-${LB_ARCHITECTURES}.gz|${LB_DISTRIBUTION}/main/Contents-${LB_ARCHITECTURES}.gz|g' \
    "$LB_KERNEL_SCRIPT"

if grep -nE '\$\{LB_(PARENT_)?DISTRIBUTION\}/Contents-' "$LB_KERNEL_SCRIPT"; then
    echo "ERROR: Contents URL patch was not applied."
    exit 1
fi

echo "========== PATCHED CONTENTS URL =========="
grep -n 'main/Contents-' "$LB_KERNEL_SCRIPT"

# Fix legacy rsvg command in Ubuntu live-build.
LB_SYSLINUX_SCRIPT="/usr/lib/live/build/lb_binary_syslinux"

if [[ ! -f "$LB_SYSLINUX_SCRIPT" ]]; then
    echo "ERROR: live-build syslinux script not found."
    exit 1
fi

sudo sed -i \
    -e 's|chroot/usr/bin/rsvg librsvg2-bin|chroot/usr/bin/rsvg-convert librsvg2-bin|g' \
    -e 's|/usr/bin/rsvg ]|/usr/bin/rsvg-convert ]|g' \
    -e 's|Echo_error "/usr/bin/rsvg - no such file"|Echo_error "/usr/bin/rsvg-convert - no such file"|g' \
    -e 's|Chroot chroot "rsvg --format png --height 480 --width 640 splash.svg splash.png"|Chroot chroot "rsvg-convert --format png --height 480 --width 640 splash.svg -o splash.png"|g' \
    -e 's|rsvg --format png --height 480 --width 640 "${_TARGET}/splash.svg" "${_TARGET}/splash.png"|rsvg-convert --format png --height 480 --width 640 "${_TARGET}/splash.svg" -o "${_TARGET}/splash.png"|g' \
    "$LB_SYSLINUX_SCRIPT"

echo "========== PATCHED RSVG COMMANDS =========="
grep -n 'rsvg' "$LB_SYSLINUX_SCRIPT"

printf '\n%s\n' '========== TOOL VERSIONS =========='
lb --version
debootstrap --version | head -n 1
xorriso -version | head -n 2
mksquashfs -version | head -n 1

printf '\n%s\n' '========== RUNTIME MOUNT CAPABILITIES =========='
if ! test -c /dev/loop-control; then
    echo 'ERROR: /dev/loop-control is missing.'
    exit 1
fi
sudo losetup -f

# The runner preflight already tested bind/proc mounts. Recheck the required
# bind/proc operations here before invoking live-build.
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

printf '\n%s\n' '========== CONFIGURE MINIMAL DEBIAN 13 LIVE =========='
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/config/package-lists"
cd "$BUILD_DIR"

cat > config/package-lists/00-smoke.list.chroot <<'PACKAGES'
live-boot
systemd-sysv
linux-image-amd64
ca-certificates
syslinux-utils
PACKAGES

# Keep the initially installed kernel meta-package from upgrading during
# live-build's later binary-stage apt dist-upgrade.
# Ubuntu's live-build 3.0~a57 processes local chroot hooks from config/hooks/*.chroot.
mkdir -p config/hooks

cat > config/hooks/999-hold-kernel-meta.chroot <<'HOOK'
#!/bin/sh
set -eu

echo "========== HOLD KERNEL META-PACKAGE =========="

if ! dpkg-query -W \
    -f='${db:Status-Status}\n' \
    linux-image-amd64 2>/dev/null | grep -qx installed; then
    echo "ERROR: linux-image-amd64 is not installed."
    exit 1
fi

apt-mark hold linux-image-amd64

if ! apt-mark showhold | grep -Fxq linux-image-amd64; then
    echo "ERROR: Failed to hold linux-image-amd64."
    exit 1
fi

echo "PASS: linux-image-amd64 is held."
HOOK

chmod +x config/hooks/999-hold-kernel-meta.chroot

echo "========== REGISTERED CHROOT HOOKS =========="
find config/hooks -maxdepth 1 -type f -name '*.chroot' -printf '%f\n' | sort

if [[ ! -x config/hooks/999-hold-kernel-meta.chroot ]]; then
    echo "ERROR: Kernel hold hook is missing or not executable."
    exit 1
fi

# Create a local ISOLINUX theme with a valid empty bootlogo CPIO archive.
if [[ ! -d /usr/share/live/build/bootloaders/isolinux ]]; then
    echo "ERROR: Default ISOLINUX theme is missing."
    exit 1
fi

mkdir -p config/bootloaders/isolinux

cp -a \
    /usr/share/live/build/bootloaders/isolinux/. \
    config/bootloaders/isolinux/

printf '' | cpio -o -H newc \
    > config/bootloaders/isolinux/bootlogo

echo "========== ISOLINUX BOOTLOGO =========="
file config/bootloaders/isolinux/bootlogo
ls -lh config/bootloaders/isolinux/bootlogo

# Provide legacy Syslinux paths expected by Ubuntu live-build.
mkdir -p config/includes.chroot/usr/lib/syslinux

if [[ ! -s /usr/lib/ISOLINUX/isolinux.bin ]]; then
    echo "ERROR: isolinux.bin is missing on the build runner."
    exit 1
fi

if [[ ! -s /usr/lib/syslinux/modules/bios/vesamenu.c32 ]]; then
    echo "ERROR: vesamenu.c32 is missing on the build runner."
    exit 1
fi

install -D -m 0644 \
    /usr/lib/ISOLINUX/isolinux.bin \
    config/includes.chroot/usr/lib/syslinux/isolinux.bin

install -D -m 0644 \
    /usr/lib/syslinux/modules/bios/vesamenu.c32 \
    config/includes.chroot/usr/lib/syslinux/vesamenu.c32

echo "========== SYSLINUX COMPATIBILITY FILES =========="
ls -lh config/includes.chroot/usr/lib/syslinux/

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
    --bootappend-live 'boot=live components hostname=fermi-smoke username=user quiet'

# Add the correct Debian 13 security repository.
sudo install -d -m 0755 config/archives

SECURITY_REPOSITORY='deb https://security.debian.org/debian-security/ trixie-security main contrib non-free non-free-firmware'

# Repository used during image construction.
printf '%s\n' "$SECURITY_REPOSITORY" \
    | sudo tee config/archives/00-debian-security.list.chroot > /dev/null

# Repository available in the resulting Live system.
printf '%s\n' "$SECURITY_REPOSITORY" \
    | sudo tee config/archives/00-debian-security.list.binary > /dev/null

echo "========== DEBIAN SECURITY REPOSITORIES =========="
cat config/archives/00-debian-security.list.chroot
cat config/archives/00-debian-security.list.binary

printf '\n%s\n' '========== BUILD ISO =========='
sudo lb build

# Confirm that the chroot hook ran and held the kernel meta-package.
if ! grep -Fq 'PASS: linux-image-amd64 is held.' "$LOG_FILE"; then
    echo "ERROR: Kernel hold hook did not run successfully."
    exit 1
fi

echo "PASS: Kernel meta-package hold was applied during the build."

# Require a successful security InRelease fetch; do not accept Ign/Err lines.
if ! grep -Eiq \
    '^(Hit|Get):[0-9]+ https://security\.debian\.org/debian-security trixie-security InRelease' \
    "$LOG_FILE"; then
    echo "ERROR: Debian Trixie security repository was not successfully reached."
    exit 1
fi

echo "PASS: Debian Trixie security repository InRelease was fetched successfully."

printf '\n%s\n' '========== VERIFY ISO =========='
ISO_FILE="$(find "$BUILD_DIR" -maxdepth 1 -type f -name '*.iso' -print -quit)"
if [[ -z "$ISO_FILE" ]]; then
    echo 'ERROR: live-build finished but no ISO file was found.'
    exit 1
fi

file "$ISO_FILE"
xorriso -indev "$ISO_FILE" -toc
ISO_BYTES="$(stat -c '%s' "$ISO_FILE")"
ISO_SHA256="$(sha256sum "$ISO_FILE" | awk '{print $1}')"

{
    echo 'Result: SUCCESS'
    echo 'Distribution: Debian 13 (Trixie)'
    echo 'Image type: minimal Live ISO (smoke test; no Xfce/NVIDIA patches yet)'
    echo "ISO filename: $(basename "$ISO_FILE")"
    echo "ISO bytes: $ISO_BYTES"
    echo "ISO SHA256: $ISO_SHA256"
    echo "Runner kernel: $(uname -r)"
    echo "Build log: $LOG_FILE"
} | tee "$MANIFEST"

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
        echo '## Debian Trixie Live Build Smoke Test'
        echo
        echo '- Result: **SUCCESS**'
        echo '- Target: Debian 13 (Trixie), amd64'
        echo '- Image: minimal Live ISO; Xfce and Fermi GPU patches are not included in this smoke test.'
        echo "- ISO: $(basename "$ISO_FILE")"
        echo "- Size: $ISO_BYTES bytes"
        echo "- SHA256: $ISO_SHA256"
    } >> "$GITHUB_STEP_SUMMARY"
fi

echo
echo 'SUCCESS: minimal Debian Trixie Live ISO built and inspected.'
echo "- ISO: $(basename "$ISO_FILE")"
echo "- SHA256: $ISO_SHA256"
