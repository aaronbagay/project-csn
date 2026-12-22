#!/usr/bin/env bash
# Prepare the two files that terraform/opnsense.tf uploads:
#   opnsense.qcow2         OPNsense's prebuilt disk image, verified and enlarged
#   opnsense-config.iso    opnsense/config.xml with your root password hash
# Run it before `terraform apply`. Running it again reuses the disk image and
# makes a new config ISO.

# Unlike the verify scripts this one uses -e, which stops at the first error:
# nothing after a failed download or signature check should run.
set -euo pipefail

VERSION="26.7"
IMAGE="OPNsense-${VERSION}-nano-amd64.img"
MIRROR="https://pkg.opnsense.org/releases/mirror"
# The checksum and key come from this repo, not from the download server, so a
# tampered server can't supply a matching pair. Both are published at
# https://github.com/opnsense/changelog/blob/master/community/26.7/26.7
SHA256="28d5e2f37e40d87468a924e3006ef10e2ddc6de485b85333d9e3958c84d0cb9d"
DISK_SIZE="20G" # the most it can grow to; the file starts far smaller

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBLIC_KEY="${REPO}/opnsense/OPNsense-${VERSION}.pub"
OUT="${HOME}/.cache/project-csn"
mkdir -p "${OUT}"

# Work in a temporary folder that is deleted however the script ends.
WORK="$(mktemp -d "${OUT}/work.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

if [[ -f "${OUT}/opnsense.qcow2" ]]; then
  echo "Reusing ${OUT}/opnsense.qcow2"
else
  echo "Downloading OPNsense ${VERSION} (about 470 MB)"
  curl -fL --output "${WORK}/${IMAGE}.bz2" "${MIRROR}/${IMAGE}.bz2"
  curl -fsSL --output "${WORK}/${IMAGE}.sig" "${MIRROR}/${IMAGE}.sig"

  echo "Verifying the checksum and signature"
  echo "${SHA256}  ${WORK}/${IMAGE}.bz2" | sha256sum --check --quiet
  bunzip2 "${WORK}/${IMAGE}.bz2"
  openssl base64 -d -in "${WORK}/${IMAGE}.sig" -out "${WORK}/image.sig"
  openssl dgst -sha256 -verify "${PUBLIC_KEY}" \
    -signature "${WORK}/image.sig" "${WORK}/${IMAGE}"

  # qcow2 only takes up the space that is used. OPNsense grows its file system
  # to fill the new size on first boot.
  qemu-img convert -f raw -O qcow2 "${WORK}/${IMAGE}" "${WORK}/opnsense.qcow2"
  qemu-img resize -q "${WORK}/opnsense.qcow2" "${DISK_SIZE}"
  mv "${WORK}/opnsense.qcow2" "${OUT}/opnsense.qcow2"
fi

# -s hides what you type, -r keeps backslashes, -p shows a prompt.
read -rsp "Choose the OPNsense root password: " password
echo
read -rsp "Type it again: " again
echo
[[ -n "${password}" ]] || { echo "The password is empty." >&2; exit 1; }
[[ "${password}" == "${again}" ]] || { echo "The passwords differ." >&2; exit 1; }

# -6 is SHA-512 with a random salt. The password goes in through stdin, because
# command arguments are visible to other users in `ps`.
hash="$(openssl passwd -6 -stdin <<<"${password}")"

# umask 077: only you can read the files made from here on.
umask 077
mkdir "${WORK}/conf"
config="$(<"${REPO}/opnsense/config.xml")"
printf '%s\n' "${config/@ROOT_PASSWORD_HASH@/"${hash}"}" >"${WORK}/conf/config.xml"

rm -f "${OUT}/opnsense-config.iso"
# -r adds Rock Ridge, which keeps the lowercase file names OPNsense looks for.
xorriso -as mkisofs -quiet -r -V CSN_CONFIG -o "${OUT}/opnsense-config.iso" \
  -graft-points conf="${WORK}/conf"

echo "Ready in ${OUT}. Next: terraform apply"
