# Fermi Debian Live — GitHub Actions Preflight

این بسته فقط محیط Runner عمومی GitHub Actions را بررسی می‌کند. هنوز Debian، Mesa، Nouveau یا فایل ISO دانلود/Build نمی‌شوند.

## هدف

پیش از ساخت اصلی ISO، یک بار بررسی می‌کنیم Runner استاندارد `ubuntu-24.04` چه قابلیت‌هایی دارد:

- CPU، RAM و فضای آزاد دیسک
- دسترسی sudo و CAP_SYS_ADMIN
- bind mount و mount کردن proc در VM میزبان
- namespace و loop device (صرفاً تشخیص؛ چیزی ساخته یا تغییر داده نمی‌شود)
- وجود ابزارهای پایه

Workflow فقط با `workflow_dispatch` اجرا می‌شود؛ روی هر push یا schedule اجرا نخواهد شد.

## ساخت مخزن عمومی

1. در GitHub یک مخزن عمومی با نام `fermi-debian-live` بساز.
2. محتویات این پوشه را در ریشهٔ مخزن قرار بده.
3. در تب **Actions**، اجرای Workflow را فعال کن، اگر GitHub درخواست کرد.
4. وارد **Actions → Runner preflight → Run workflow** شو.
5. شاخهٔ `main` را انتخاب کن و فقط یک بار اجرا کن.
6. گزارش کامل را از بخش log مرحلهٔ `Run runner diagnostics` کپی کن و برای بررسی بفرست.

## هزینه و محدودیت‌ها

- فقط از Runner استاندارد `ubuntu-24.04` استفاده می‌شود؛ هیچ Larger Runner انتخاب نشده است.
- برای مخزن عمومی، استفاده از Runner استاندارد طبق مستندات فعلی GitHub رایگان است.
- این workflow فقط تشخیصی است و از اینترنت برای دریافت سورس یا بسته‌های پروژه استفاده نمی‌کند.
- این مخزن از Actions به‌عنوان پراکسی دانلود، VPN، mirror یا سرویس عمومی انتقال فایل استفاده نمی‌کند.

## فایل‌ها

- `.github/workflows/runner-preflight.yml`: اجرای دستی و محدودشدهٔ آزمایش
- `scripts/runner-preflight.sh`: تست‌های فقط‌تشخیصی

## نکتهٔ ایمنی

اسکریپت mountهای آزمایشی را بلافاصله unmount می‌کند و برای آن‌ها فقط مسیر موقت داخل `/tmp` می‌سازد. هیچ دیسک واقعی، پارتیشن، USB یا فایل‌سیستم دائمی Mount یا Format نمی‌شود.
