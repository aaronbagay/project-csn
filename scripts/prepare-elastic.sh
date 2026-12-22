#!/usr/bin/env bash
# Prepare the two files that terraform/elastic.tf uploads:
#   elastic.qcow2      Ubuntu Server 24.04's cloud image, verified and enlarged
#   elastic-seed.iso   the settings in cloud-init/elastic/ with your public key
# It also makes ~/.ssh/csn_ed25519, an SSH key used only for the lab.
# Run it before `terraform apply`. Running it again reuses the image and the
# key, and makes a new seed ISO.
set -euo pipefail # stop at the first error, so nothing unverified gets used

# A dated release never changes, so this checksum stays correct. It comes from
# SHA256SUMS in the same folder on the server. Keeping it here means that a
# changed download is noticed.
RELEASE="20261213"
IMAGE="ubuntu-24.04-server-cloudimg-amd64.img"
MIRROR="https://cloud-images.ubuntu.com/releases/noble/release-${RELEASE}"
SHA256="ce8aacfc51dca2628edf87901336f21d0443bb9961d8523e727f33d76c2c77e2"
DISK_SIZE="100G" # the most it can grow to; the file starts far smaller

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${HOME}/.cache/project-csn"
KEY="${HOME}/.ssh/csn_ed25519"
mkdir -p "${OUT}"

# Work in a temporary folder that is deleted however the script ends.
WORK="$(mktemp -d "${OUT}/work.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [[ -f "${OUT}/elastic.qcow2" ]]; then
  echo "Reusing ${OUT}/elastic.qcow2"
else
  echo "Downloading Ubuntu Server 24.04 (about 600 MB)"
  curl -fL --output "${WORK}/${IMAGE}" "${MIRROR}/${IMAGE}"

  echo "Verifying the checksum"
  echo "${SHA256}  ${WORK}/${IMAGE}" | sha256sum --check --quiet

  # The .img file is already in qcow2 format, so it only needs a bigger limit.
  # Ubuntu grows its file system to fill the new size on first boot.
  qemu-img resize -q -f qcow2 "${WORK}/${IMAGE}" "${DISK_SIZE}"
  mv "${WORK}/${IMAGE}" "${OUT}/elastic.qcow2"
fi

# A separate key means that a leaked lab key opens nothing else of yours.
# ssh-keygen asks for a passphrase. Only the public half (.pub) goes into the
# VM. The private half stays in ~/.ssh.
if [[ -f "${KEY}" ]]; then
  echo "Reusing ${KEY}"
else
  install -d -m 700 "${HOME}/.ssh" # a folder only you can open
  ssh-keygen -t ed25519 -f "${KEY}" -C "project-csn lab"
fi

# Ubuntu looks for a CD with the volume name "cidata" at first boot, and reads
# these three files from it. -r keeps their lowercase names.
mkdir "${WORK}/seed"
cp "${REPO}/cloud-init/elastic/"{meta-data,network-config} "${WORK}/seed/"
public_key="$(<"${KEY}.pub")"
user_data="$(<"${REPO}/cloud-init/elastic/user-data")"
printf '%s\n' "${user_data/@SSH_PUBLIC_KEY@/"${public_key}"}" >"${WORK}/seed/user-data"

rm -f "${OUT}/elastic-seed.iso"
xorriso -as mkisofs -quiet -r -V cidata -o "${OUT}/elastic-seed.iso" "${WORK}/seed"

echo "Ready. Next: terraform apply"
