#!/usr/bin/env bash
# Verify the Elastic VM before Ansible installs anything on it. Start
# csn-opnsense and csn-elastic first.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
set -uo pipefail

export LIBVIRT_DEFAULT_URI="qemu:///system"
TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"
VM="csn-elastic"
IP="10.10.10.10"
KEY="${HOME}/.ssh/csn_ed25519"

fails=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }

# check <description> <command...>: PASS if the command succeeds, FAIL otherwise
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

vm_is_only_on_management() {
  [[ "$(virsh domiflist "${VM}" | awk '$2 == "network" {print $3}')" == "csn-management" ]]
}

plan_is_clean() { terraform -chdir="${TF_DIR}" plan -input=false -detailed-exitcode; }

# These options make ssh ignore the host key. A rebuilt VM gets a new one, and
# this script sends nothing secret. Don't copy them for everyday logins.
SSH_OPTIONS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR -o ConnectTimeout=5)

# Log in once and send every command through that one connection. It is faster,
# and ssh asks for your key's passphrase only once.
SOCKET_DIR="$(mktemp -d)"
SHARED=(-o ControlMaster=auto -o ControlPersist=yes -o "ControlPath=${SOCKET_DIR}/ssh")

close_connection() {
  ssh "${SHARED[@]}" -O exit "csn@${IP}" 2>/dev/null
  rm -rf "${SOCKET_DIR}"
}
trap close_connection EXIT

# in_vm <command>: run a command inside the VM, logged in with the lab key
in_vm() {
  ssh "${SSH_OPTIONS[@]}" "${SHARED[@]}" -i "${KEY}" -o IdentitiesOnly=yes "csn@${IP}" "$1"
}

# Knock without a key, which is always refused. The refusal lists the login
# methods that the server accepts.
knock() {
  ssh "${SSH_OPTIONS[@]}" -o PreferredAuthentications=none "csn@${IP}" true 2>&1
}

ssh_answers() { [[ "$(knock)" == *"Permission denied"* ]]; }

# "publickey" has to be the only method in the list.
only_keys_are_accepted() { [[ "$(knock)" == *"Permission denied (publickey)."* ]]; }

echo "== VM =="
check "${VM} is running" vm_is_running
check "${VM} does not start with the host" vm_autostart_is_off
check "${VM} is on the management network and no other" vm_is_only_on_management
check "terraform plan shows no changes" plan_is_clean

echo "== Login =="
# The first boot takes a minute or so, so keep trying for up to three minutes.
# An open port is not enough: Ubuntu opens it before the SSH server is ready.
for _ in {1..36}; do
  ssh_answers && break
  sleep 5
done
# This runs outside check, so that ssh can ask for your key's passphrase.
if in_vm true; then
  pass "the lab key logs in as csn"
else
  fail "the lab key logs in as csn"
  echo
  echo "The other checks need a login. Look at: virsh -c qemu:///system console ${VM}"
  exit 1
fi
check "passwords are not accepted" only_keys_are_accepted

echo "== Inside the VM =="
# --wait returns when the first-boot setup is over, and fails if it had errors.
check "cloud-init finished without errors" in_vm "cloud-init status --wait"
check "it runs Ubuntu 24.04" in_vm "grep -q 'VERSION_ID=\"24.04\"' /etc/os-release"
check "its name is elastic" in_vm "[ \"\$(hostname)\" = elastic ]"
check "sudo works without a password" in_vm "sudo -n true"
check "it has 4 CPUs" in_vm "[ \"\$(nproc)\" -eq 4 ]"
# Linux keeps some memory and disk space for itself, so these are a bit under
# the 10 GB and 100 GB in elastic.tf.
check "it has about 10 GB of memory" in_vm "[ \"\$(free -m | awk '/^Mem:/ {print \$2}')\" -ge 9500 ]"
check "the file system fills the 100 GB disk" in_vm "[ \"\$(df -BG --output=size / | tail -1 | tr -dc 0-9)\" -ge 94 ]"

echo "== Network, through OPNsense =="
check "OPNsense is the default gateway" in_vm "ip route show default | grep -q 'via 10.10.10.1 '"
check "it can look up Elastic's download server" in_vm "getent hosts artifacts.elastic.co"
check "it can download from Elastic over HTTPS" \
  in_vm "curl -fsS --max-time 15 -o /dev/null https://artifacts.elastic.co/GPG-KEY-elasticsearch"
# Alerts and logs are useless with the wrong time, so the clock has to be synced.
check "its clock is synchronized" in_vm "[ \"\$(timedatectl show -p NTPSynchronized --value)\" = yes ]"

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
