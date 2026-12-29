#!/usr/bin/env bash
# Prepare the two CDs that terraform/win11.tf uploads. Terraform reads them from
# ~/.cache/project-csn, outside the repo, because the repo is public.
#
#   scripts/prepare-win11.sh ~/Downloads/<the Windows ISO>
#
# Get the ISO from Microsoft's Evaluation Center: Windows 11 Enterprise, 64-bit,
# English (United States).
set -euo pipefail

# Windows 11 Enterprise Evaluation 26H2, build 26300.9457. Microsoft replaces the
# ISO now and then. For a newer one, update this line with its sha256sum.
ISO_SHA256="bc3f24086ebadc94489066b5ad78089e2cf5c3491e90e790bb81a2b199c10e38"

SSH_VERSION="9.8.3.0"
SSH_URL="https://github.com/PowerShell/Win32-OpenSSH/releases/download/v${SSH_VERSION}p2-Preview/OpenSSH-Win64-v${SSH_VERSION}.msi"
SSH_SHA256="c8a8c7e21136a099665c2fad9accb41152d129466b719ea71678bab665e03389"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${HOME}/.cache/project-csn"
KEY="${HOME}/.ssh/csn_ed25519"

if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo "Usage: scripts/prepare-win11.sh <path to the Windows 11 ISO>" >&2
  exit 1
fi
if [[ ! -f "${KEY}.pub" ]]; then
  echo "No lab key at ${KEY}.pub. Run scripts/prepare-elastic.sh first." >&2
  exit 1
fi

mkdir -p "${OUT}"
WORK="$(mktemp -d "${OUT}/work.XXXXXX")"
trap 'rm -rf "${WORK}"' EXIT

echo "Verifying the Windows ISO (8 GB, so this takes a moment)"
echo "${ISO_SHA256}  $1" | sha256sum --check --quiet
# A link instead of a second 8 GB copy. Keep the ISO where it is.
ln -sf "$(realpath "$1")" "${OUT}/win11.iso"

echo "Downloading OpenSSH ${SSH_VERSION} for Windows"
mkdir "${WORK}/seed"
curl -fsSL --output "${WORK}/seed/openssh.msi" "${SSH_URL}"
echo "${SSH_SHA256}  ${WORK}/seed/openssh.msi" | sha256sum --check --quiet

# The password is for the Windows login screen, and for attacks from Kali that log
# in with one. Use one that you use nowhere else: it stays readable on the seed CD,
# to anyone who gets into the VM.
read -rsp "Password for the Windows user csn: " password && echo
read -rsp "Again: " again && echo
if [[ -z "${password}" || "${password}" != "${again}" ]]; then
  echo "The passwords are empty or don't match." >&2
  exit 1
fi

# Windows expects the word "Password" stuck to the end, then UTF-16 and base64.
encoded="$(printf '%sPassword' "${password}" | iconv -f UTF-8 -t UTF-16LE | base64 -w0)"
answers="$(<"${REPO}/windows/autounattend.xml")"
printf '%s\n' "${answers//@PASSWORD@/"${encoded}"}" >"${WORK}/seed/autounattend.xml"
cp "${REPO}/windows/setup.ps1" "${KEY}.pub" "${WORK}/seed/"

# -J adds the long file names that Windows reads. Only you can read the result,
# because of the password.
rm -f "${OUT}/win11-seed.iso"
(umask 077 && xorriso -as mkisofs -quiet -J -r -V CSN-SEED -o "${OUT}/win11-seed.iso" "${WORK}/seed")

echo "Ready. Next: terraform apply"
