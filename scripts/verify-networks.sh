#!/usr/bin/env bash
# Verify the Project CSN lab networks after `terraform apply`.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
# It only reads: it never creates, changes or removes a network.

# -u: using an unset variable is an error, which catches typos in names.
# -o pipefail: a pipeline fails if any command in it fails, not only the last.
# There is no -e, because one failed check must not stop the rest.
set -uo pipefail

# Ask the system-wide libvirt daemon, the same one Terraform uses.
# virsh reads this variable, so no command below needs "-c qemu:///system".
export LIBVIRT_DEFAULT_URI="qemu:///system"

# Find terraform/ relative to this file, so the script works from any folder.
TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"

fails=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }

# check <description> <command...>: PASS if the command succeeds, FAIL otherwise
check() {
  local desc="$1"
  shift # drop the description, so "$@" is now only the command
  if "$@" >/dev/null 2>&1; then pass "${desc}"; else fail "${desc}"; fi
}

# net_info_yes <network> <field>: is this field "yes" in `virsh net-info`?
net_info_yes() {
  local info
  info="$(virsh net-info "$1")" || return 1
  grep -Eq "^$2:[[:space:]]+yes" <<<"${info}"
}

# xml_has <network> <text>: does the network's XML contain this text?
xml_has() {
  local xml
  xml="$(virsh net-dumpxml "$1")" || return 1
  [[ "${xml}" == *"$2"* ]]
}

# xml_lacks <network> <text>: the opposite, but a missing network still fails.
# Without the "|| return 1", a network that does not exist would give empty XML,
# and empty XML contains no <forward>, so the check would wrongly PASS.
xml_lacks() {
  local xml
  xml="$(virsh net-dumpxml "$1")" || return 1
  [[ "${xml}" != *"$2"* ]]
}

# host_ipv4 <bridge>: print the host's IPv4 addresses on a bridge, one per line.
# In `ip -o -4 addr show`, the fourth column is the address, e.g. 10.10.10.254/24.
host_ipv4() { ip -o -4 addr show dev "$1" | awk '{print $4}'; }

# host_ipv4_is <bridge> <expected>: exact match. Expect "" for no address.
host_ipv4_is() {
  local actual
  actual="$(host_ipv4 "$1")" || return 1 # fails if the bridge does not exist
  [[ "${actual}" == "$2" ]]
}

# With -detailed-exitcode, plan exits 0 for no changes, 1 for an error and
# 2 for pending changes. Only 0 counts as success, so check() can use it as is.
# -input=false makes Terraform fail rather than stop to ask a question.
plan_is_clean() { terraform -chdir="${TF_DIR}" plan -input=false -detailed-exitcode; }

# check_network <network> <bridge> <host address, or "" for none>
check_network() {
  local net="$1" bridge="$2" address="$3"

  echo "== ${net} =="
  check "${net} exists and is active" net_info_yes "${net}" Active
  check "${net} starts when the host boots" net_info_yes "${net}" Autostart
  check "${net} uses bridge ${bridge}" xml_has "${net}" "<bridge name='${bridge}'"
  check "${net} is isolated (no <forward>)" xml_lacks "${net}" "<forward"
  check "${net} has libvirt DHCP off (no <dhcp>)" xml_lacks "${net}" "<dhcp"
  # ${address:-no IPv4 address} prints the second part when address is empty.
  check "host has ${address:-no IPv4 address} on ${bridge}" host_ipv4_is "${bridge}" "${address}"
}

check_network csn-management csn-mgmt "10.10.10.254/24"
# Only management needs this: libvirt runs no DNS on a network with no address.
check "csn-management has libvirt DNS off" xml_has csn-management "<dns enable='no'/>"
check_network csn-victim csn-victim ""
check_network csn-attacker csn-attacker ""

echo "== Terraform =="
check "terraform plan shows no changes" plan_is_clean

echo
echo "${fails} failed"
# The last command sets the script's exit code: 0 only if nothing failed.
[[ "${fails}" -eq 0 ]]
