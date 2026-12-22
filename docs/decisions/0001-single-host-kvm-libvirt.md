# 0001. Single-host KVM/libvirt, defined as code

Status: accepted

## Context

The lab previously ran on a dedicated Proxmox VE node with a separate backup server and firewall. That node's RAM failed and its disks are no longer available, so the VMs and their snapshots cannot be restored. The lab has to be rebuilt either way.

The replacement host is a 12-core / 24-thread Ubuntu workstation with 64 GB RAM. It is also used as a daily machine, so the lab must be isolated from the host's own network and easy to shut down.

## Decision

- Run the lab on KVM/libvirt on the Ubuntu host. This is the same virtualization layer Proxmox uses.
- Define networks and VMs with Terraform (libvirt provider) and configure them with Ansible, instead of restoring images.
- Keep the lab network isolated (no NAT or forwarding to the home LAN) and put an OPNsense VM on it as the gateway, so lab addressing stays `10.10.10.0/24`.
- Treat VM images as disposable and rebuild from code. Do not rely on snapshots as the only copy of a known-good state.

## Consequences

- The lab can be rebuilt, or a single victim reset, from the repository.
- Elastic state (Fleet enrollments, saved objects, alert history) is data, not code. Detection rules are exported into `detections/` so they survive a rebuild.
- Windows evaluation images expire; rebuilding is the expected renewal path.
- Windows image builds and Active Directory promotion are the most fragile parts to automate and are done last.
- Attacker and victim VMs share a machine with a daily-use OS. Shared folders and clipboard sharing stay off, no VM is bridged to the host's physical NIC, and VMs are shut down when not in use.
