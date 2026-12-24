# Debian 13 Fermi i3 Live — Custom Builder

این پوشه یک مسیر جدا برای ساخت نسخهٔ سفارشی است. فایل Smoke Test قبلی دست‌نخورده می‌ماند و همچنان به‌عنوان سابقهٔ موفق زیرساخت Live Build حفظ می‌شود.

## هدف خروجی

- Debian 13 Trixie Live، معماری amd64
- Xorg + i3 (بدون Xfce و بدون Display Manager)
- NVIDIA GT 730 GF108، شناسهٔ PCI برابر `10DE:0F02`
- کرنل نسخه‌دار Debian Trixie Backports: `7.3.8+deb13-amd64`، همراه `linux-modules` و `linux-headers` متناظر؛ هر سه با نسخهٔ `7.3.8-1~bpo13+1` قفل می‌شوند
- Nouveau DKMS نسخهٔ `3.1.1`؛ نام بستهٔ DKMS برابر `nouveau-dkms` و نام ماژول کرنل `nouveau` است
- حساب Live با نام `fermi` و رمز پیش‌فرض `live`؛ عضو گروه‌های `render`، `systemd-journal` و `sudo`. فقط دو فرمان `fermi-install-firmware` و `fermi-load-driver` بدون رمز sudo اجرا می‌شوند؛ سایر فرمان‌های مدیریتی رمز `live` می‌خواهند. X با وجود نصب `xinit` خودکار اجرا نمی‌شود و باید دستی شروع شود.
- Mesa `26.3.2` با patch queue تگ `v26.3.2-1` برای NVK/NAK
- ابزارهای تشخیص سخت‌افزار، نصب محلی Firmware اختصاصی NVC1، مانیتورینگ فقط‌خواندنی فن/دما و تست دستی Vulkan

## ایمنی اولین بوت

Nouveau به‌صورت خودکار در شروع سیستم بارگذاری نمی‌شود:

- فایل systemd modules-load بستهٔ DKMS با `/etc/modules-load.d/nouveau.conf -> /dev/null` mask می‌شود. مؤلفه‌های `xinit` و `sudo` در live-config غیرفعال‌اند تا X خودکار اجرا نشود و sudo عمومی بدون رمز فعال نشود.
- قانون modprobe و پارامتر بوت `modprobe.blacklist=nouveau` جلوی بارگذاری خودکار را می‌گیرند؛ فرمان `fermi-load-driver` به‌صورت عمدی و دستی از `modprobe --ignore-install` استفاده می‌کند.
- ماژول DKMS باید برای کرنل Live ساخته شود و مسیر `updates/dkms` تأیید شود؛ fallback به ماژول داخل کرنل پذیرفته نمی‌شود.
- چهار Firmware اختصاصی NVC1 داخل مخزن عمومی یا ISO قرار نمی‌گیرند. آن‌ها را روی ویندوز/WSL در D: استخراج کن و بعد از بوت Live از پارتیشن NTFS با `fermi-install-firmware` نصب کن. تا قبل از نصب هر چهار فایل، `fermi-load-driver` عمداً متوقف می‌شود.
- Memory reclocking، synthetic clocks و `NvDynClkGov` صریحاً غیرفعال می‌مانند. `nouveau-utils` و daemon مربوط به clock governor نصب/فعال نمی‌شود.
- X و i3 خودکار اجرا نمی‌شوند. ابتدا در کنسول ماژول را دستی بارگذاری کن، سپس با `fermi-fan-watch` دما و فن را بررسی کن. فقط اگر رفتار فن عادی بود `fermi-start-i3` را اجرا کن.
- Vulkan به‌صورت خودکار اجرا نمی‌شود. `fermi-vkinfo` و `fermi-vkcube` فقط با دستور دستی اجرا می‌شوند.

`blacklist` و `install /bin/false` جلوی بارگذاری خودکار از مسیرهای معمول modprobe را می‌گیرند؛ فرمان دستی با `--ignore-install` از این قفل عبور می‌کند. این تنظیمات جایگزین مشاهدهٔ واقعی فن/دما روی کارت مشخص کاربر نیستند.

## Firmware اختصاصی GF108 (باید محلی نگه داشته شود)

فایل‌های باینری NVC1 به‌دلیل شرایط مجوز NVIDIA داخل ISO یا مخزن عمومی قرار نمی‌گیرند. روی WSL ویندوز و از ریشهٔ مخزن اجرا کن:

```bash
bash scripts/extract-fermi-firmware.sh
```

این فایل‌ها روی D: باقی می‌مانند و در زمان بوت Live از پارتیشن Windows با دستور `fermi-install-firmware` وارد سیستم زنده می‌شوند. راهنمای دقیق mount در `firmware/nouveau/README.md` است. هرگز فایل‌های باینری را commit نکن.

## ساخت در GitHub Actions

۱. محتویات این پوشه را به ریشهٔ مخزن `fermi-debian-live` اضافه کن، بدون اینکه `scripts/livebuild-smoke.sh` را جایگزین کنی.

۲. فایل Workflow جدید در این مسیر قرار می‌گیرد:

```text
.github/workflows/livebuild-fermi.yml
```

۳. فایل‌ها را Commit و Push کن. سپس از GitHub Actions، Workflow با نام **Debian 13 Fermi i3 Custom Live** را با `Run workflow` اجرا کن.

Artifact اصلی با نام `fermi-debian13-i3-nvk-live` خواهد بود. گزارش مستقل با نام `fermi-debian13-i3-build-report` ذخیره می‌شود.

## منابع نسخه‌بندی‌شده

- Nouveau DKMS v3.1.1: https://github.com/Twilight0/nouveau-dkms/releases/tag/v3.1.1
- Debian kernel 7.3.8: https://packages.debian.org/trixie-backports/kernel/linux-image-7.3.8%2Bdeb13-amd64
- Debian kernel modules 7.3.8: https://packages.debian.org/trixie-backports/kernel/linux-modules-7.3.8%2Bdeb13-amd64
- Debian headers 7.3.8: https://packages.debian.org/trixie-backports/kernel/linux-headers-7.3.8%2Bdeb13-amd64
- i3 package: https://packages.debian.org/trixie/i3
- suckless-tools (provides dmenu): https://packages.debian.org/trixie/suckless-tools
- NVK Fermi patch queue: https://github.com/Twilight0/vulkan-nouveau-aliveos/tree/v26.3.2-1

در توضیح Release پروژه NVK به patch queue شماره‌های `0001` تا `0017` اشاره شده، اما `PKGBUILD` همان تگ `v26.3.2-1` فایل‌های `0001` تا `0022` را فهرست می‌کند. این Builder فهرست ۲۲تایی و SHA-256های خود `PKGBUILD` را مبنا می‌گیرد.

## دستورات پس از بوت

ابتدا در کنسول Live پارتیشن D: ویندوز را پیدا و mount کن. به‌جای مقدار نمونه، نام واقعی پارتیشن NTFS را از `lsblk -f` بردار:

```bash
lsblk -f
sudo mkdir -p /mnt/windows-data
sudo mount -t ntfs-3g /dev/REPLACE_WITH_D_PARTITION /mnt/windows-data
fermi-status
sudo fermi-install-firmware /mnt/windows-data/Fermi-Live-Project/Repo/firmware/nouveau
sudo fermi-load-driver
fermi-fan-watch
```

با `Ctrl+C` مانیتور فن را متوقف کن. فقط اگر فن و دما طبیعی بودند، ادامه بده:

```bash
fermi-start-i3
```

داخل i3:

```bash
fermi-vkinfo
fermi-vkcube
```

برای گزارش:

```bash
fermi-collect
```

## وضعیت اعتبارسنجی

فایل‌ها از نظر ساختار Bash و YAML بررسی می‌شوند، اما Build واقعی این نسخه هنوز در GitHub Actions اجرا نشده و ISO آن روی GT 730 GF108 بوت نشده است. انتظار موفقیت DKMS یا NVK را نتیجهٔ اثبات‌شده در نظر نگیر؛ خروجی نخستین Build سفارشی برای اصلاح سازگاری بسته‌ها و Meson بررسی می‌شود.
