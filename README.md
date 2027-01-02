# Project CSN

A purple-team home lab built as code. Every exercise follows the same loop: emulate one ATT&CK technique, predict the telemetry, hunt for it, write a detection, then prove the detection with formal test cases.

> **Status:** in progress. The lab is being rebuilt from scratch as code on a single Ubuntu host. The status table below shows what exists today.

## What this repo contains

| Path | Contents |
| --- | --- |
| `labs/` | One report per exercise, written from `labs/_template.md`. Hypothesis first, then evidence, rule, and test cases. |
| `detections/` | Detection rules as files: Sigma sources and exported Elastic rules, one per technique. |
| `terraform/` | Libvirt networks, disks and VMs. |
| `opnsense/` | The firewall's configuration imported at first boot. |
| `cloud-init/` | First-boot settings for the Ubuntu and Kali VMs: login, name and network. |
| `windows/` | The answer file and setup script for the unattended Windows 11 install. |
| `ansible/` | Configuration of the VMs: Elastic stack, agents, Atomic Red Team, attacker tooling. |
| `scripts/` | Host setup and verification scripts. |
| `docs/` | Host setup guide, architecture notes and decision records. |

## The exercise loop

1. Read the Atomic test with `-ShowDetails` only. Run nothing.
2. Write a hypothesis before running anything: expected data source, event IDs and fields, process chain, and what would prove it wrong. It is never edited afterward.
3. Prepare and run the attack.
4. Compare the results with the prediction before writing a query.
5. Save the rule, re-run, then run formal test cases: re-run, benign look-alike, near miss.
6. Write the report and update the tracker.

"No alert" only counts when the event is logged and an alerts export taken after a full rule cycle shows nothing.

## Lab at a glance

- **Host:** Ubuntu workstation running KVM/libvirt. The host is also a daily-use machine, so the lab network is isolated and has no route to the home LAN.
- **Lab network:** management `10.10.10.0/24`, victim `10.10.20.0/24`, and attacker `10.10.30.0/24`, defined in `terraform/`. Victim and attacker have no internet unless a firewall rule is switched on.
- **SIEM:** Elastic with Fleet; Elastic Agent and Sysmon on Windows endpoints, auditd on Linux.
- **Emulation:** Atomic Red Team, plus Caldera in later tiers.

| VM | Role | Defined in code | Configured in code |
| --- | --- | --- | --- |
| OPNsense | Lab gateway and firewall | Yes | Yes |
| Elastic | SIEM and Fleet Server | Yes | Yes |
| Windows 11 victim | Endpoint with Sysmon | Yes | Yes |
| Kali | Attacker | Yes | Yes |
| Linux victim | Endpoint with auditd | No | No |
| Windows Server DC | Active Directory | No | No |
| Zeek/Suricata sensor | Network detection | No | No |

This table gets updated as each VM is brought under code.

## ATT&CK coverage

| Technique | Lab | Detected on first run | Rule |
| --- | --- | --- | --- |
| T1046 Network Service Discovery | [Lab 01](labs/Lab01-T1046-port-scan.md) | Yes, by hunting | [CSN - Port Scan against Windows](detections/elastic/T1046-port-scan-windows.ndjson) |

## Rebuilding the lab

1. **Prepare the host.** Run `scripts/install-host-prereqs.sh`, log out and back in, then run `scripts/verify-host.sh`. It must report `0 failed`. See [`docs/host-setup.md`](docs/host-setup.md).
2. **Create the networks and the VMs.** Run `scripts/prepare-opnsense.sh`, `scripts/prepare-elastic.sh` and `scripts/prepare-kali.sh`, in that order. Then, in `terraform/`, run `terraform init` and `terraform apply`. From the repo root, run `scripts/verify-networks.sh`. It must report `0 failed`.
3. **Set up the firewall.** Start it with `virsh -c qemu:///system start --console csn-opnsense`, press Enter at the configuration importer prompt and type `cd0`. Then run `scripts/verify-opnsense.sh`. It must report `0 failed`.
4. **Start the Elastic VM.** With the firewall running, run `virsh -c qemu:///system start csn-elastic`, then `scripts/verify-elastic-vm.sh`. It must report `0 failed`.
5. **Install Elastic.** Run `scripts/prepare-elastic-secrets.sh`. Then, in `ansible/`, run `ansible-playbook elastic.yml`. From the repo root, run `scripts/verify-elastic.sh`. It must report `0 failed`. Kibana is at `https://10.10.10.10:5601`.
6. **Start the Kali VM.** With the firewall running and its internet switch off, run `virsh -c qemu:///system start csn-kali`, then `scripts/verify-kali-vm.sh`. It must report `0 failed`.
7. **Install the attack tools.** In the OPNsense web GUI at `https://10.10.10.1`, enable the rule "SWITCH: internet for victim and attacker" and apply. In `ansible/`, run `ansible-playbook kali.yml`. Disable the rule again and apply. From the repo root, run `scripts/verify-kali-tools.sh`. It must report `0 failed`.
8. **Install Windows 11.** Download the Windows 11 Enterprise evaluation ISO (64-bit, English) from Microsoft's Evaluation Center and run `scripts/prepare-win11.sh <path to the ISO>`. Then run `terraform apply` in `terraform/`. If it changes the management network, shut down the running VMs first. Start the firewall, then the Windows VM, and press a key for it so that it starts from the disc:

   ```bash
   export LIBVIRT_DEFAULT_URI=qemu:///system
   virsh start csn-win11
   for _ in {1..8}; do virsh send-key csn-win11 KEY_SPACE; sleep 1; done
   ```

   Windows installs itself in about 10 minutes and restarts a few times. Watch it in virt-manager. It is done when the lock screen appears and stays, not at the first login.
9. **Activate Windows.** The evaluation needs the internet once to start its 90 days. Turn on the internet switch as in step 7, run `ssh -i ~/.ssh/csn_ed25519 csn@10.10.20.10 'cscript //nologo C:\Windows\System32\slmgr.vbs /ato'`, and turn the switch off again. Then run `scripts/verify-win11-vm.sh`. It must report `0 failed`.
10. **Set up Windows as a victim.** With OPNsense, Elastic and Windows running, run `ansible-playbook windows.yml` in `ansible/`. It installs Sysmon, Elastic Agent, PowerShell 7 and Atomic Red Team's files, and needs no internet on the VM. From the repo root, run `scripts/verify-win11-tools.sh`. It must report `0 failed`. Then run `scripts/win11-clean-copy.sh save` once, and `scripts/win11-clean-copy.sh restore` after each test to go back to that state.
11. **Build the other VMs.** Not available yet.

## Scope and safety

- The lab is isolated from any production or home network. Attack tooling runs only against VMs in this lab.
- Only public tooling is used (Atomic Red Team, Caldera). No custom malware or payloads are published here.
- No secrets are committed. Secrets live in an Ansible Vault file or an untracked variables file; see `.gitignore` and the pre-commit configuration.
- Windows evaluation media is not distributed. Obtain it from Microsoft.
