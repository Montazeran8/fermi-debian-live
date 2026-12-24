#!/usr/bin/env bash
set -Eeuo pipefail

PASS=0
FAIL=0
WARN=0
TMPROOT=""

cleanup() {
  if [[ -n "${TMPROOT}" && -d "${TMPROOT}" ]]; then
    if mountpoint -q "${TMPROOT}/proc" 2>/dev/null; then
      sudo umount "${TMPROOT}/proc" || true
    fi
    if mountpoint -q "${TMPROOT}/dst" 2>/dev/null; then
      sudo umount "${TMPROOT}/dst" || true
    fi
    sudo rm -rf "${TMPROOT}" || true
  fi
}
trap cleanup EXIT

pass() { printf 'PASS: %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf 'FAIL: %s\n' "$1"; FAIL=$((FAIL+1)); }
warn() { printf 'WARN: %s\n' "$1"; WARN=$((WARN+1)); }
section() { printf '\n========== %s ==========\n' "$1"; }

section "RUNNER IDENTITY"
printf 'Date UTC: '; date -u '+%Y-%m-%d %H:%M:%S'
printf 'User: '; id
printf 'Kernel: '; uname -a
printf 'OS release:\n'; cat /etc/os-release
printf '\nCPU:\n'; nproc; lscpu | grep -E '^(Model name|CPU\(s\)|Thread|Core|Socket)' || true
printf '\nMemory:\n'; grep -E '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo
printf '\nDisk:\n'; df -hT / /tmp "$GITHUB_WORKSPACE" 2>/dev/null || df -hT /

section "PRIVILEGES"
if [[ "$EUID" -eq 0 ]]; then
  pass "Running as root"
elif sudo -n true 2>/dev/null; then
  pass "Passwordless sudo available"
else
  fail "No root or passwordless sudo"
fi

if command -v capsh >/dev/null 2>&1; then
  if sudo capsh --print 2>/dev/null | grep -q 'cap_sys_admin'; then
    pass "CAP_SYS_ADMIN appears in capability set"
  else
    warn "CAP_SYS_ADMIN not shown by capsh (mount tests are authoritative)"
  fi
else
  warn "capsh is not installed; skipping capability text check"
fi

section "TEMPORARY MOUNT TESTS"
TMPROOT="$(mktemp -d /tmp/fermi-preflight.XXXXXX)"
sudo mkdir -p "$TMPROOT/src" "$TMPROOT/dst" "$TMPROOT/proc"
printf 'fermi-preflight\n' | sudo tee "$TMPROOT/src/probe.txt" >/dev/null

if sudo mount --bind "$TMPROOT/src" "$TMPROOT/dst" 2>"$TMPROOT/bind.err"; then
  if [[ -f "$TMPROOT/dst/probe.txt" ]]; then
    pass "Bind mount works and exposes test file"
  else
    fail "Bind mount succeeded but test file is not visible"
  fi
  sudo umount "$TMPROOT/dst" && pass "Bind mount unmounted cleanly" || fail "Could not unmount bind test"
else
  fail "Bind mount blocked: $(tr '\n' ' ' < "$TMPROOT/bind.err")"
fi

if sudo mount -t proc proc "$TMPROOT/proc" 2>"$TMPROOT/proc.err"; then
  pass "proc mount works"
  sudo umount "$TMPROOT/proc" && pass "proc mount unmounted cleanly" || fail "Could not unmount proc test"
else
  fail "proc mount blocked: $(tr '\n' ' ' < "$TMPROOT/proc.err")"
fi

section "NAMESPACE / LOOP DEVICE (DIAGNOSTIC ONLY)"
if unshare --user --map-root-user true >/dev/null 2>&1; then
  pass "User namespace available"
else
  warn "User namespace unavailable"
fi
if unshare --mount true >/dev/null 2>&1; then
  pass "Mount namespace available"
else
  warn "Mount namespace unavailable"
fi
if [[ -e /dev/loop-control ]]; then
  pass "/dev/loop-control exists"
  if sudo losetup -f >/dev/null 2>&1; then
    pass "An unused loop device is available"
  else
    warn "No unused loop device reported"
  fi
else
  warn "/dev/loop-control does not exist"
fi

section "TOOLS"
for tool in git curl sudo mount umount chroot debootstrap lb mksquashfs xorriso; do
  if command -v "$tool" >/dev/null 2>&1; then
    printf 'FOUND: %-12s %s\n' "$tool" "$(command -v "$tool")"
  else
    printf 'MISSING: %s\n' "$tool"
  fi
done

section "SUMMARY"
printf 'PASS=%d WARN=%d FAIL=%d\n' "$PASS" "$WARN" "$FAIL"
if (( FAIL > 0 )); then
  printf 'RESULT: Runner is not yet cleared for live-build.\n'
  exit 1
fi
printf 'RESULT: Mount/chroot prerequisites passed to the extent tested. This is not an ISO build.\n'
