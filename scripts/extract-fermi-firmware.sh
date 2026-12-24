#!/usr/bin/env bash
set -Eeuo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${FERMI_FIRMWARE_WORK:-$(dirname "$REPO_ROOT")/fermi-firmware-work}"
DRIVER_VERSION='325.15'
DRIVER_NAME="NVIDIA-Linux-x86_64-${DRIVER_VERSION}.run"
DRIVER_URL="https://us.download.nvidia.com/XFree86/Linux-x86_64/${DRIVER_VERSION}/${DRIVER_NAME}"
EXTRACTOR_URL='https://raw.githubusercontent.com/envytools/firmware/master/extract_firmware.py'
OUTPUT_DIR="$REPO_ROOT/firmware/nouveau"

command -v curl >/dev/null 2>&1 || { echo 'ERROR: curl is required.' >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo 'ERROR: Python 3 is required.' >&2; exit 1; }
command -v sha256sum >/dev/null 2>&1 || { echo 'ERROR: sha256sum is required.' >&2; exit 1; }

mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

if [[ ! -s "$DRIVER_NAME" ]]; then
    echo "Downloading official NVIDIA Linux driver $DRIVER_VERSION (extract-only source)."
    curl --fail --location --retry 3 --retry-delay 2 "$DRIVER_URL" -o "$DRIVER_NAME"
fi

if [[ ! -d "NVIDIA-Linux-x86_64-${DRIVER_VERSION}" ]]; then
    chmod +x "$DRIVER_NAME"
    sh "./$DRIVER_NAME" --extract-only
fi

curl --fail --location --retry 3 --retry-delay 2 "$EXTRACTOR_URL" -o extract_firmware.py
python3 extract_firmware.py

mkdir -p "$OUTPUT_DIR"
REQUIRED=(nvc1_fuc409c nvc1_fuc409d nvc1_fuc41ac nvc1_fuc41ad)
for firmware in "${REQUIRED[@]}"; do
    if [[ ! -s "$WORK_DIR/$firmware" ]]; then
        echo "ERROR: Extractor did not produce $firmware." >&2
        echo 'No firmware was copied into the repository.' >&2
        exit 1
    fi
done

for firmware in "${REQUIRED[@]}"; do
    install -m 0644 "$WORK_DIR/$firmware" "$OUTPUT_DIR/$firmware"
done

(
    cd "$OUTPUT_DIR"
    sha256sum "${REQUIRED[@]}" > SHA256SUMS
)

echo 'PASS: all four GF108/NVC1 context-switch firmware files were extracted.'
echo "Output directory: $OUTPUT_DIR"
cat "$OUTPUT_DIR/SHA256SUMS"
echo
echo 'Keep these proprietary firmware blobs out of the public Git repository.'
