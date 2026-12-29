#!/usr/bin/env bash
# Verify the victim's software and that its events reach Elastic, after
# ansible/windows.yml. Start csn-opnsense, csn-elastic and csn-win11 first.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../ansible" || exit 1
IP="10.10.20.10"
KEY="${HOME}/.ssh/csn_ed25519"
CA="${HOME}/.cache/project-csn/csn-ca.crt"
ES="https://10.10.10.10:9200"
KIBANA="https://10.10.10.10:5601"

fails=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }

# check <description> <command...>: PASS if the command succeeds, FAIL otherwise
check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then pass "${desc}"; else fail "${desc}"; fi
}

password="$(ansible-vault view group_vars/elastic/vault.yml |
  awk -F'"' '/^vault_elastic_password:/ {print $2}')"
[[ -n "${password}" ]] || { echo "Can't read the password from the vault." >&2; exit 1; }

# ---- Windows, as in verify-win11-vm.sh ----

SOCKET_DIR="$(mktemp -d)"
SSH_OPTIONS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR -o ConnectTimeout=5
  -o ControlMaster=auto -o ControlPersist=yes -o "ControlPath=${SOCKET_DIR}/ssh"
  -i "${KEY}" -o IdentitiesOnly=yes)
SSH=(ssh "${SSH_OPTIONS[@]}" "csn@${IP}")

close_connection() {
  "${SSH[@]}" -O exit 2>/dev/null
  rm -rf "${SOCKET_DIR}"
}
trap close_connection EXIT

# run_in <program> <PowerShell>: run it in Windows PowerShell or PowerShell 7
run_in() {
  local encoded
  encoded="$(printf '%s' "\$ProgressPreference = 'SilentlyContinue'; $2" \
    | iconv -f UTF-8 -t UTF-16LE | base64 -w0)"
  "${SSH[@]}" "$1 -NoProfile -EncodedCommand ${encoded}"
}
windows_powershell() { run_in powershell.exe "$1"; }
powershell_7() { run_in 'C:\progra~1\PowerShell\7\pwsh.exe' "$1"; }

# is_true <PowerShell expression>: succeeds if the VM says it is true
is_true() { windows_powershell "if ($1) { exit 0 } else { exit 1 }"; }

# PowerShell remoting over SSH, which New-PSSession -HostName uses, asks the server
# for a "subsystem" called powershell. Sending it nothing makes PowerShell answer
# with a complaint, and that answer proves that it is there.
ssh_offers_powershell() {
  [[ "$(timeout 20 ssh "${SSH_OPTIONS[@]}" -s "csn@${IP}" powershell </dev/null)" == *"unknown element"* ]]
}

# ---- Elastic, as in verify-elastic.sh ----

get() {
  curl --silent --fail --max-time 20 --cacert "${CA}" \
    --config <(printf 'user = "elastic:%s"\n' "${password}") "$@"
}

# json <python expression>: test the JSON on stdin, which is available as d
json() { python3 -c "import json, sys; d = json.load(sys.stdin); sys.exit(not ($1))"; }

agent_is_online() {
  get "${KIBANA}/api/fleet/agents" \
    | json '"online" in [a["status"] for a in d["items"] if a["policy_id"] == "windows-policy"]'
}

# arrived <index pattern> <search>: did a matching event from the last 15 minutes
# reach Elasticsearch? It tries for up to three minutes, because the agent sends
# events in batches.
arrived() {
  for _ in {1..18}; do
    get --get "${ES}/$1/_count" \
      --data-urlencode "q=($2) AND @timestamp:[now-15m TO now]" | json 'd["count"] > 0' && return
    sleep 10
  done
  return 1
}

# The second run of a good playbook finds nothing left to do.
playbook_changes_nothing() {
  local recap
  recap="$(ansible-playbook windows.yml | grep -E '^(csn-win11|localhost) +:')" || return 1
  [[ "$(grep -c 'changed=0 .*unreachable=0 .*failed=0 ' <<<"${recap}")" -eq 2 ]]
}

# This runs outside check, so that ssh can ask for your key's passphrase.
if ! windows_powershell 'exit 0'; then
  echo "Can't log in to Windows. Run scripts/verify-win11-vm.sh first." >&2
  exit 1
fi

echo "== Software =="
check "Sysmon is running" is_true "(Get-Service Sysmon).Status -eq 'Running'"
check "Elastic Agent is running" is_true "(Get-Service 'Elastic Agent').Status -eq 'Running'"
check "PowerShell 7 is installed" powershell_7 "if (\$PSVersionTable.PSVersion.Major -ne 7) { exit 1 }"
check "SSH offers PowerShell 7 for remoting" ssh_offers_powershell
check "Atomic Red Team's tests are there" \
  is_true "Test-Path C:\\AtomicRedTeam\\atomics\\T1059.003\\T1059.003.yaml"

echo "== Defender =="
check "it is on" is_true "(Get-MpComputerStatus).RealTimeProtectionEnabled"
check "it skips Atomic Red Team's folders and nothing else" \
  is_true "-not (Compare-Object (Get-MpPreference).ExclusionPath @('C:\\AtomicRedTeam', \"\$env:LOCALAPPDATA\\Temp\\AtomicRedTeam\", \"\$env:LOCALAPPDATA\\Temp\\ExternalPayloads\"))"

echo "== Ansible =="
check "running the playbook again changes nothing" playbook_changes_nothing

# Each test leaves a random word in one kind of event, and then looks for that
# event in Elasticsearch. So a PASS covers the whole way there.
echo "== Events, from Windows to Elasticsearch (can take a few minutes) =="
word="csncheck$(openssl rand -hex 6)"
windows_powershell "cmd.exe /c echo ${word}sysmon" >/dev/null
windows_powershell "Write-Output ${word}five" >/dev/null
powershell_7 "Write-Output ${word}seven" >/dev/null
# Nothing listens on port 4444, so Windows Firewall drops this and logs it.
timeout 3 bash -c "</dev/tcp/${IP}/4444" 2>/dev/null

check "the Windows agent is online in Fleet" agent_is_online
check "Sysmon: a started process (event 1)" \
  arrived "logs-windows.sysmon_operational-*" "event.code:1 AND process.command_line:*${word}sysmon*"
check "Windows PowerShell: the code it ran (event 4104)" \
  arrived "logs-windows.powershell_operational-*" \
  "event.code:4104 AND winlog.channel:Microsoft-Windows-PowerShell* AND powershell.file.script_block_text:*${word}five*"
check "PowerShell 7: the code it ran (event 4104)" \
  arrived "logs-windows.powershell_operational-*" \
  "event.code:4104 AND winlog.channel:PowerShellCore* AND powershell.file.script_block_text:*${word}seven*"
check "Windows Firewall: a blocked connection (event 5152 or 5157)" \
  arrived "logs-system.security-*" "event.code:(5152 OR 5157)"

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
