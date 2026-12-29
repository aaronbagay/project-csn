#!/usr/bin/env bash
# Verify the Windows 11 VM, after Windows has installed itself and been activated.
# Start csn-opnsense and csn-win11 first, with OPNsense's internet switch off.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
set -uo pipefail

export LIBVIRT_DEFAULT_URI="qemu:///system"
TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"
VM="csn-win11"
IP="10.10.20.10"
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

vm_is_only_on_victim() {
  [[ "$(virsh domiflist "${VM}" | awk '$2 == "network" {print $3}')" == "csn-victim" ]]
}

host_has_route() { [[ "$(ip route show 10.10.20.0/24)" == *"via 10.10.10.1 dev csn-mgmt"* ]]; }

# Exit code 0 means no changes, 2 means changes, 1 means an error.
plan_is_clean() { terraform -chdir="${TF_DIR}" plan -input=false -detailed-exitcode; }

# Log in once and send every command through that connection, as in the other
# verify scripts. The host key is ignored, because a rebuilt VM gets a new one.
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

# in_vm <PowerShell>: run it inside the VM. It travels as base64, because quotes
# would otherwise have to survive bash, ssh, cmd.exe and PowerShell.
in_vm() {
  local encoded
  encoded="$(printf '%s' "\$ProgressPreference = 'SilentlyContinue'; $1" \
    | iconv -f UTF-8 -t UTF-16LE | base64 -w0)"
  "${SSH[@]}" "powershell.exe -NoProfile -EncodedCommand ${encoded}"
}

# is_true <PowerShell expression>: succeeds if the VM says it is true
is_true() { in_vm "if ($1) { exit 0 } else { exit 1 }"; }

# ssh_answers: the SSH server replies. It refuses this login, which is fine.
ssh_answers() {
  local reply
  reply="$(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    -o ConnectTimeout=5 -o PreferredAuthentications=none "csn@${IP}" true 2>&1)"
  [[ "${reply}" == *"Permission denied"* ]]
}

# times_out <address> <port>: a connection from the VM gets no answer within 5
# seconds. OPNsense drops packets silently, so a refusal would mean one got through.
times_out() {
  is_true "-not (New-Object Net.Sockets.TcpClient).ConnectAsync('$1', $2).Wait(5000)"
}

clock_matches_host() {
  local theirs ours
  theirs="$(in_vm '[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()' | tr -dc 0-9)"
  ours="$(date +%s)"
  [[ -n "${theirs}" ]] && ((ours - theirs <= 5 && theirs - ours <= 5))
}

echo "== VM =="
check "${VM} is running" vm_is_running
check "${VM} does not start with the host" vm_autostart_is_off
check "${VM} is on the victim network and no other" vm_is_only_on_victim
check "this host reaches the victim network through OPNsense" host_has_route
check "terraform plan shows no changes" plan_is_clean

echo "== Login =="
# Give Windows up to 3 minutes to start.
for _ in {1..36}; do
  ssh_answers && break
  sleep 5
done

# This runs outside check, so that ssh can ask for your key's passphrase.
if in_vm 'exit 0'; then
  pass "the lab key logs in as csn"
else
  fail "the lab key logs in as csn"
  echo
  echo "The other checks need a login. Look at the VM's screen in virt-manager."
  exit 1
fi

echo "== Inside the VM =="
check "setup.ps1 ran to the end" is_true "Test-Path C:\\csn-setup-done.txt"
check "it runs Windows 11 Enterprise Evaluation" \
  is_true "(Get-CimInstance Win32_OperatingSystem).Caption -like '*Windows 11 Enterprise Evaluation*'"
# Status 1 is "licensed". The ID is Windows itself, as opposed to Office.
check "Windows is activated" \
  is_true "Get-CimInstance SoftwareLicensingProduct -Filter \"ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND LicenseStatus=1\""
check "its name is win11-victim" is_true "\$env:COMPUTERNAME -eq 'win11-victim'"
check "csn has administrator rights" \
  is_true "([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')"
check "Secure Boot is on" is_true "Confirm-SecureBootUEFI"
check "the TPM is ready" is_true "(Get-Tpm).TpmReady"
check "it has 4 CPUs" is_true "[Environment]::ProcessorCount -eq 4"
check "it has about 6 GB of memory" \
  is_true "(Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory -gt 5.5GB"
check "Windows fills the 80 GB disk" is_true "(Get-Volume -DriveLetter C).Size -gt 75GB"
check "its time zone is Saskatchewan's" is_true "(Get-TimeZone).Id -eq 'Canada Central Standard Time'"
check "its clock matches this host's" clock_matches_host
check "no password is stored for automatic login" \
  is_true "-not (Get-ItemProperty 'HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon').DefaultPassword"
check "Setup's copy of the answer file is gone" \
  is_true "-not (Test-Path C:\\Windows\\Panther\\unattend-original.xml)"
check "hibernation is off" \
  is_true "(Get-ItemProperty 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Power').HibernateEnabled -eq 0"

echo "== Network, through OPNsense =="
check "OPNsense is the default gateway" \
  is_true "(Get-NetRoute -DestinationPrefix 0.0.0.0/0).NextHop -eq '10.10.20.1'"
check "it cannot reach the internet (the switch is off)" times_out 9.9.9.9 53
check "it cannot reach this host" times_out 10.10.10.254 22

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
