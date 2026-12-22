# Host setup

Prepares an Ubuntu workstation to host the lab: KVM/libvirt, UEFI and TPM emulation for Windows 11 guests, Terraform and Ansible.

## Steps

```
scripts/install-host-prereqs.sh   # installs packages, enables libvirtd, adds you to the libvirt and kvm groups
# log out and back in so the group membership applies
scripts/verify-host.sh            # PASS/FAIL checklist; exits non-zero on any FAIL
```

The install script is idempotent and needs sudo. The verify script is the acceptance test for this step: the host is ready when it reports `0 failed`. Warnings (for example, no `pre-commit`) do not block.

Thresholds can be changed per run:

```
MIN_RAM_GB=32 MIN_FREE_GB=200 LIBVIRT_IMAGES_DIR=/var/lib/libvirt/images scripts/verify-host.sh
```

## What the checks cover

| Group | Checks |
| --- | --- |
| Hardware | CPU virtualization flags, `/dev/kvm` present and usable, RAM, free disk for VM images |
| Virtualization stack | `virsh`, `qemu-img`, `libvirtd` active, group membership, connection to `qemu:///system`, `default` NAT network |
| Windows 11 guests | OVMF with Secure Boot, `swtpm`, an ISO tool for cloud-init images |
| Automation | `terraform`, `ansible`, `ansible-lint`, `pre-commit` |

## Notes

- **Virtualization disabled in firmware.** If the CPU flag or `/dev/kvm` checks fail on a machine that should support it, enable Intel VT-x or AMD SVM in the BIOS/UEFI.
- **Group membership.** `usermod -aG` only applies to new sessions. If the group checks fail right after installing, log out and back in.
- **AppArmor and storage.** On Ubuntu, libvirt confines each VM with AppArmor. Disk images outside `/var/lib/libvirt/` are blocked unless you add a local override. Keep the lab's storage pool under `/var/lib/libvirt/images` or a subdirectory of it, or put the pool on a separate mount at that path.
- **The libvirt Terraform provider is not installed by apt.** `terraform init` downloads it from the registry. The current line is 0.9.x, a rewrite of the provider, so tutorials written for 0.7 and 0.8 use different resource names and will not match. Pin the version in `terraform/` when the first resources are added.
- **Terraform repository.** `install-host-prereqs.sh` adds HashiCorp's signed apt repository. You can verify the signing key fingerprint against HashiCorp's install documentation.
- **Ansible version.** `ansible` comes from Ubuntu's repositories. When the Active Directory work starts, the `microsoft.ad` collection may need a newer `ansible-core`; that will be handled in that step.
- **Daily-driver safety.** The packages installed here do not change your host's network. Lab networks are created later by Terraform as isolated libvirt networks.
