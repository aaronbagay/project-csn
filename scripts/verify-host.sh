#!/usr/bin/env bash
# Verify the host prerequisites for Project CSN.
# Prints PASS / FAIL / WARN for each check. Exits non-zero if any check FAILs.
#
# Overrides (environment variables):
#   LIBVIRT_IMAGES_DIR  where VM disks will live   (default /var/lib/libvirt/images)
#   MIN_RAM_GB          minimum total RAM          (default 32)
#   MIN_FREE_GB         minimum free disk space    (default 150)
set -uo pipefail

USER="${USER:-$(id -un)}"
IMAGES_DIR="${LIBVIRT_IMAGES_DIR:-/var/lib/libvirt/images}"
MIN_RAM_GB="${MIN_RAM_GB:-32}"
MIN_FREE_GB="${MIN_FREE_GB:-150}"

fails=0
warns=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }
warn() { printf 'WARN  %s\n' "$1"; warns=$((warns + 1)); }

have() { command -v "$1" >/dev/null 2>&1; }

# check <description> <command...>: PASS if the command succeeds, FAIL otherwise
check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "${desc}"; else fail "${desc}"; fi
}

# check_warn <description> <command...>: PASS if the command succeeds, WARN otherwise
check_warn() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "${desc}"; else warn "${desc}"; fi
}

cpu_virt_flags() { grep -Eq '(vmx|svm)' /proc/cpuinfo; }
kvm_usable() { [[ -r /dev/kvm && -w /dev/kvm ]]; }
in_group() { [[ " $(id -nG) " == *" $1 "* ]]; }
libvirt_system_reachable() { virsh -c qemu:///system list --all; }
default_net_active() {
  local info
  info="$(virsh -c qemu:///system net-info default)" || return 1
  grep -Eq '^Active:[[:space:]]+yes' <<<"${info}"
}
any_file_matches() { compgen -G "$1" >/dev/null; }
iso_tool() { have xorriso || have genisoimage || have mkisofs; }

ram_gb() { awk '/MemTotal/ {printf "%d", $2 / 1024 / 1024}' /proc/meminfo; }
free_gb() {
  local dir="$1"
  while [[ ! -d "${dir}" && "${dir}" != "/" ]]; do dir="$(dirname "${dir}")"; done
  df -BG --output=avail "${dir}" | tail -1 | tr -dc '0-9'
}

echo "== Hardware =="
check "CPU exposes virtualization extensions (vmx/svm)" cpu_virt_flags
check "/dev/kvm exists" test -e /dev/kvm
check "/dev/kvm is readable and writable by ${USER} (log out/in after group changes)" kvm_usable
ram="$(ram_gb)"
if [[ "${ram}" -ge "${MIN_RAM_GB}" ]]; then
  pass "RAM ${ram} GB >= ${MIN_RAM_GB} GB"
else
  fail "RAM ${ram} GB < ${MIN_RAM_GB} GB"
fi
free="$(free_gb "${IMAGES_DIR}")"
if [[ "${free:-0}" -ge "${MIN_FREE_GB}" ]]; then
  pass "Free disk ${free} GB >= ${MIN_FREE_GB} GB for ${IMAGES_DIR}"
else
  fail "Free disk ${free:-0} GB < ${MIN_FREE_GB} GB for ${IMAGES_DIR}"
fi

echo "== Virtualization stack =="
check "virsh is installed" have virsh
check "qemu-img is installed" have qemu-img
check "libvirtd service is active" systemctl is-active --quiet libvirtd
check "${USER} is in the libvirt group (log out/in after adding)" in_group libvirt
check "${USER} is in the kvm group (log out/in after adding)" in_group kvm
check "libvirt system connection works (qemu:///system)" libvirt_system_reachable
check_warn "libvirt 'default' NAT network is active (used as the OPNsense WAN)" default_net_active

echo "== Windows 11 guest support =="
check "UEFI firmware (OVMF) is installed" any_file_matches '/usr/share/OVMF/OVMF_CODE*.fd'
check "Secure Boot capable OVMF firmware is installed" any_file_matches '/usr/share/OVMF/OVMF_CODE*ms*.fd'
check "swtpm (TPM emulator) is installed" have swtpm
check "ISO tool for cloud-init images (xorriso, genisoimage or mkisofs)" iso_tool

echo "== Automation tools =="
check "terraform is installed" have terraform
check "ansible is installed" have ansible
check_warn "ansible-lint is installed (also run in CI)" have ansible-lint
check_warn "pre-commit is installed (secret scan before each commit)" have pre-commit
check_warn "git is installed" have git

echo
echo "${fails} failed, ${warns} warnings"
[[ "${fails}" -eq 0 ]]
