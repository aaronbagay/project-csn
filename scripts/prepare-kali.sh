#!/bin/bash

set -euo pipefail

RELEASE="2026.4"
IMAGE="kali-linux-${RELEASE}-cloud-genericcloud-amd64.tar.xz"
MIRROR="https://kali.download/cloud-images/kali-${RELEASE}"
SHA256="88b9117a6de9b9ec909a72284bbad96e3922cc6680d19226800c570639bb1cc6"
DISK_SIZE="40G"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${HOME}/.cache/project-csn"
KEY="${HOME}/.ssh/csn_ed25519"

if [[ ! -f "${KEY}.pub" ]]; then
  echo "No lab key at ${KEY}.pub. Run scripts/prepare-elastic.sh first." >&2
  exit 1
fi

mkdir -p "${OUT}"
WORK="$(mktemp -d "${OUT}/work.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [[ -f "${OUT}/kali.qcow2" ]]; then
  echo "Reusing ${OUT}/kali.qcow2"
else
  echo "Downloading Kali ${RELEASE} (about 250 MB)"
  curl -fL --output "${WORK}/${IMAGE}" "${MIRROR}/${IMAGE}"

  echo "Verifying the checksum"
  echo "${SHA256}  ${WORK}/${IMAGE}" | sha256sum --check --quiet

  echo "Converting it to qcow2"
  tar -xf "${WORK}/${IMAGE}" -C "${WORK}" disk.raw
  qemu-img convert -f raw -O qcow2 "${WORK}/disk.raw" "${WORK}/kali.qcow2"
  qemu-img resize -q -f qcow2 "${WORK}/kali.qcow2" "${DISK_SIZE}"
  mv "${WORK}/kali.qcow2" "${OUT}/kali.qcow2"
fi

mkdir "${WORK}/seed"
cp "${REPO}/cloud-init/kali/"{meta-data,network-config} "${WORK}/seed/"
public_key="$(<"${KEY}.pub")"
user_data="$(<"${REPO}/cloud-init/kali/user-data")"
printf '%s\n' "${user_data/@SSH_PUBLIC_KEY@/"${public_key}"}" >"${WORK}/seed/user-data"

rm -f "${OUT}/kali-seed.iso"
xorriso -as mkisofs -quiet -r -V cidata -o "${OUT}/kali-seed.iso" "${WORK}/seed"

echo "Ready. Next: terraform apply"
