# GF108 / NVC1 Nouveau firmware input

These four NVC1 context-switch firmware files are extracted locally from an NVIDIA Linux driver. They are proprietary driver components and are deliberately not embedded in the ISO, builder ZIP, public repository, or public GitHub Actions artifacts.

Required files:

- `nvc1_fuc409c`
- `nvc1_fuc409d`
- `nvc1_fuc41ac`
- `nvc1_fuc41ad`

## Extract on the Windows/WSL project machine

From the WSL shell, in the repository root, run:

```bash
bash scripts/extract-fermi-firmware.sh
```

The script stores its NVIDIA driver extraction work directory beside the repository (on D: when the repository is under `/mnt/d`) and writes the four files here. It also writes `SHA256SUMS`. The binary files are ignored by the repository `.gitignore`; do not force-add or commit them.

## Install during the Live session

The custom Live ISO intentionally does not contain these blobs. After booting, identify the Windows D: NTFS partition with `lsblk -f`, mount it, then copy and verify the files into the running Live system:

```bash
lsblk -f
sudo mkdir -p /mnt/windows-data
sudo mount -t ntfs-3g /dev/REPLACE_WITH_D_PARTITION /mnt/windows-data
sudo fermi-install-firmware /mnt/windows-data/Fermi-Live-Project/Repo/firmware/nouveau
```

Only after that command reports success should `sudo fermi-load-driver` be run. The load command refuses to proceed if any of the four files are absent.

The upstream Nouveau documentation explains that NVC0-family firmware is extracted from the NVIDIA binary driver and is not redistributed in linux-firmware because NVIDIA's license forbids redistribution of driver components:

- https://nouveau.freedesktop.org/NVC0_Firmware.html
- https://nouveau.pages.freedesktop.org/wiki/VideoAcceleration.html

For GF108 (`NVC1`), the upstream Envytools extractor recognizes the NVC1 family and the `325.15` driver archive order:

- https://github.com/envytools/firmware/blob/master/extract_firmware.py
- https://us.download.nvidia.com/XFree86/Linux-x86_64/325.15/NVIDIA-Linux-x86_64-325.15.run

Do not force-add these binaries to the public repository.
