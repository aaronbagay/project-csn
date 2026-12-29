#!/usr/bin/env bash
set -euo pipefail

export LIBVIRT_DEFAULT_URI="qemu:///system"
TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"
VM="csn-kali"
IP="10.10.30.10"
KEY="${HOME}/.ssh/csn_ed25519"

fails=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }


check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "${desc}"; else fail "${desc}"; fi
}

vm_is_running() { [[ "$(virsh domstate "${VM}")" == "running"* ]]; }

vm_autostart_is_off() {
  local info
  info="$(virsh dominfo "${VM}")" || return 1
  grep -Eq '^Autostart:[[:space:]]+disable' <<<"${info}"
}

vm_is_only_on_attacker() {
  [[ "$(virsh domiflist "${VM}" | awk '$2 == "network" {print $3}')" == "csn-attacker" ]]
}

host_has_route() { ip route show 10.10.30.0/24 | grep -q 'via 10.10.10.1 dev csn-mgmt'; }

plan_is_clean() { terraform -chdir="${TF_DIR}" plan -input=false -detailed-exitcode; }

SSH_OPTIONS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR -o ConnectTimeout=5)

SOCKET_DIR="$(mktemp -d)"
SHARED=(-o ControlMaster=auto -o ControlPersist=yes -o "ControlPath=${SOCKET_DIR}/ssh")

close_connection() {
  ssh "${SHARED[@]}" -O exit "csn@${IP}" 2>/dev/null
  rm -rf "${SOCKET_DIR}"
}
trap close_connection EXIT

in_vm() {
  ssh "${SSH_OPTIONS[@]}" "${SHARED[@]}" -i "${KEY}" -o IdentitiesOnly=yes "csn@${IP}" "$1"
}

knock() {
  ssh "${SSH_OPTIONS[@]}" -o PreferredAuthentications=none "csn@${IP}" true 2>&1
}

ssh_answers() { [[ "$(knock)" == *"Permission denied"* ]]; }

kali_times_out() {
  in_vm "timeout 5 bash -c '</dev/tcp/$1/$2'"
  [[ "$?" -eq 124 ]]
}

clock_matches_host() {
  local theirs ours
  theirs="$(in_vm "date +%s")" || return 1
  ours="$(date +%s)"
  ((ours - theirs <= 5 && theirs - ours <= 5))
}

only_keys_are_accepted() { [[ "$(knock)" == *"Permission denied (publickey)."* ]]; }

echo "== VM =="
check "${VM} is running" vm_is_running
check "${VM} does not start with the host" vm_autostart_is_off
check "${VM} is on the attacker network and no other" vm_is_only_on_attacker
check "this host reaches the attacker network through OPNsense" host_has_route
check "terraform plan shows no changes" plan_is_clean

echo "== Login =="
for _ in {1..36}; do
    ssh_answers && break
    sleep 5
done

if in_vm true; then
    pass "the lab key logs in as csn"
else
    fail "the lab key logs in as csn"
    echo
    echo "The other checks need a login. look at: virsh -c qemu:///system console ${VM}"
    exit 1
fi
check "passwords are not accepted" only_keys_are_accepted

echo "== Inside the VM =="
check "cloud-init finished without errors" in_vm "cloud-init status --wait"
check "it runs Kali" in_vm "grep -qx 'ID=kali' /etc/os-release"
check "its name is kali" in_vm "[ \"\$(hostname)\" = kali ]"
check "sudo works without a password" in_vm "sudo -n true"
check "it has 2 CPUs" in_vm "[ \"\$(nproc)\" -eq 2 ]"
check "it has about 4 GB of memory" in_vm "[ \"\$(free -m | awk '/^Mem:/ {print \$2}')\" -ge 3700 ]"
check "the file system fills the 40 GB disk" in_vm "[ \"\$(df -BG --output=size / | tail -1 | tr -dc 0-9)\" -ge 37 ]"
check "its clock matches this host's" clock_matches_host

echo "== Network, through OPNsense =="
check "its network settings come back after a restart" in_vm "systemctl is-enabled netplan-configure.service"
check "OPNsense is the default gateway" in_vm "ip route show default | grep -q 'via 10.10.30.1 '"
check "it cannot reach the internet (the switch is off)" kali_times_out 9.9.9.9 53
check "it cannot reach this host" kali_times_out 10.10.10.254 22

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
