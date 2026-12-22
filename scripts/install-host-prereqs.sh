#!/usr/bin/env bash
# Install the host prerequisites for Project CSN on Ubuntu:
# KVM/libvirt, UEFI + TPM emulation for Windows 11 guests, Terraform, Ansible.
#
# Safe to re-run. Needs sudo. Run scripts/verify-host.sh afterwards.
set -euo pipefail

if [[ "${EUID}" -eq 0 ]]; then
  echo "Run this as your normal user (it calls sudo itself), not as root." >&2
  exit 1
fi

# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != "ubuntu" ]]; then
  echo "This script supports Ubuntu only (found: ${ID:-unknown})." >&2
  exit 1
fi
codename="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"

echo "==> Installing virtualization packages"
sudo apt-get update
sudo apt-get install -y \
  qemu-system-x86 qemu-utils \
  libvirt-daemon-system libvirt-clients dnsmasq-base \
  virtinst virt-manager \
  ovmf swtpm swtpm-tools \
  xorriso cpu-checker \
  ansible git curl gnupg pipx

# genisoimage provides the mkisofs command. Optional: not every release ships it.
sudo apt-get install -y genisoimage || echo "genisoimage not available; xorriso will be used instead."

echo "==> Adding the HashiCorp apt repository (Terraform)"
keyring=/usr/share/keyrings/hashicorp-archive-keyring.gpg
if [[ ! -f "${keyring}" ]]; then
  curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o "${keyring}"
fi
echo "deb [arch=$(dpkg --print-architecture) signed-by=${keyring}] https://apt.releases.hashicorp.com ${codename} main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
sudo apt-get update
sudo apt-get install -y terraform

echo "==> Installing ansible-lint (user-level, via pipx)"
pipx install ansible-lint || pipx upgrade ansible-lint || true
pipx ensurepath >/dev/null || true

echo "==> Enabling libvirt and adding ${USER} to the libvirt and kvm groups"
sudo systemctl enable --now libvirtd.service
sudo usermod -aG libvirt,kvm "${USER}"

cat <<'EOF'

Done. Log out and back in so the new group membership takes effect,
then run: scripts/verify-host.sh
EOF
