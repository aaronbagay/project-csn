#!/usr/bin/env bash
# Keep a clean copy of the Windows victim's disk, and go back to it after a test.
#
#   scripts/win11-clean-copy.sh save      copy the disk as it is now
#   scripts/win11-clean-copy.sh restore   throw the current disk away, use the copy
#
# Both shut Windows down first and start it again afterwards. This copies the whole
# disk instead of making a libvirt snapshot, because those have extra restrictions
# for VMs with UEFI. Events that already reached Elastic stay there when you restore.
#
# Terraform doesn't know about the copy, so "terraform destroy" won't delete it.
set -euo pipefail

export LIBVIRT_DEFAULT_URI="qemu:///system"
VM="csn-win11"
POOL="csn"
DISK="win11.qcow2"
COPY="win11-clean.qcow2"

exists() { virsh vol-info --pool "${POOL}" "$1" >/dev/null 2>&1; }
is_off() { [[ "$(virsh domstate "${VM}")" == "shut off" ]]; }

stop() {
  echo "$1" >&2
  exit 1
}

# A disk that is in use changes while it is copied, so Windows has to be off.
shut_down() {
  is_off && return
  echo "Shutting down ${VM}..."
  virsh shutdown "${VM}" >/dev/null
  for _ in {1..60}; do
    is_off && return
    sleep 5
  done
  stop "${VM} is still running after 5 minutes. Shut it down in virt-manager and try again."
}

copy() {
  echo "Copying $1 to $2. This can take a few minutes..."
  virsh vol-clone --pool "${POOL}" "$1" "$2" >/dev/null
}

case "${1:-}" in
  save)
    if exists "${COPY}"; then
      stop "There is a clean copy already. To replace it, first delete it with:
  virsh -c ${LIBVIRT_DEFAULT_URI} vol-delete --pool ${POOL} ${COPY}"
    fi
    shut_down
    copy "${DISK}" "${COPY}"
    ;;
  restore)
    exists "${COPY}" || stop "There is no clean copy. Make one with: $0 save"
    shut_down
    # The disk is missing if an earlier restore was interrupted halfway.
    if exists "${DISK}"; then virsh vol-delete --pool "${POOL}" "${DISK}" >/dev/null; fi
    copy "${COPY}" "${DISK}"
    ;;
  *)
    stop "Usage: $0 save|restore"
    ;;
esac

virsh start "${VM}" >/dev/null
echo "Done. ${VM} is starting."
