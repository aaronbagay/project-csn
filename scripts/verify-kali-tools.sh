#!/usr/bin/env bash
# Verify the attack tools, after ansible/kali.yml. Start csn-opnsense and
# csn-kali first, with OPNsense's internet switch off again.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
set -uo pipefail

IP="10.10.30.10"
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

# Log in once and send every command through that connection, as in
# verify-kali-vm.sh. The host key is ignored for the same reason as there.
SOCKET_DIR="$(mktemp -d)"
SSH=(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR -o ConnectTimeout=5
  -o ControlMaster=auto -o ControlPersist=yes -o "ControlPath=${SOCKET_DIR}/ssh"
  -i "${KEY}" -o IdentitiesOnly=yes "csn@${IP}")

close_connection() {
  "${SSH[@]}" -O exit 2>/dev/null
  rm -rf "${SOCKET_DIR}"
}
trap close_connection EXIT

# in_vm <command>: run a command inside the VM
in_vm() { "${SSH[@]}" "$1"; }

# nmap_reports <port> <state>: scan one of Kali's own ports, and compare. -sS is
# nmap's half-open scan, which needs sudo because it builds its own packets. It
# goes to 127.0.0.1, because Kali may not answer such packets to itself on its
# network address. The victim network has nothing to scan yet.
nmap_reports() { in_vm "sudo nmap -n -sS -p $1 127.0.0.1" | grep -Eq "^$1/tcp +$2 "; }

# atomic_test_is_listed: Invoke-AtomicTest loads and finds a test, here the one
# from Lab 03. -ShowDetailsBrief only prints the test's name and runs nothing.
# -anyOS is needed because it is a Windows test, and Kali would hide it.
atomic_test_is_listed() {
  local list
  list="$(in_vm "pwsh -NoProfile -Command 'Invoke-AtomicTest T1059.003 -TestNumbers 1 -ShowDetailsBrief -anyOS'")"
  [[ "${list}" == *"T1059.003-1 "* ]]
}

internet_is_blocked() {
  in_vm "timeout 5 bash -c '</dev/tcp/9.9.9.9/53'"
  [[ "$?" -eq 124 ]] # a timeout, because OPNsense drops packets silently
}

# This runs outside check, so that ssh can ask for your key's passphrase.
if ! in_vm true; then
  echo "Can't log in to Kali. Run scripts/verify-kali-vm.sh first." >&2
  exit 1
fi

check "nmap is installed" in_vm "command -v nmap"
# An open and a closed port, because a broken scan could report either for both.
check "nmap finds Kali's SSH port open" nmap_reports 22 open
check "nmap finds an unused port closed" nmap_reports 4444 closed
check "PowerShell 7 is installed" in_vm "pwsh --version | grep -q '^PowerShell 7\.'"
check "Atomic Red Team loads and finds its tests" atomic_test_is_listed
check "Kali has no internet (the switch is off again)" internet_is_blocked

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
