#!/usr/bin/env bash
# Verify Elasticsearch, Kibana and Fleet Server, after ansible/elastic.yml.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../ansible" || exit 1
IP="10.10.10.10"
CA="${HOME}/.cache/project-csn/csn-ca.crt" # the playbook copied it here
ES="https://${IP}:9200"
KIBANA="https://${IP}:5601"
FLEET="https://${IP}:8220"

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

# get <url> [curl options...]: fetch a page as the administrator. The password
# goes in through a pipe, because `ps` shows command arguments to other users.
get() {
  curl --silent --fail --max-time 20 --cacert "${CA}" \
    --config <(printf 'user = "elastic:%s"\n' "${password}") "$@"
}

# status_without_login <url>: only the HTTP status code, with no password sent
status_without_login() {
  curl --silent --max-time 20 --cacert "${CA}" --output /dev/null --write-out '%{http_code}' "$1"
}

# eventually <command...>: try for up to eight minutes. Kibana needs a minute or
# so after the VM starts. After an install, Fleet keeps showing the agent's
# errors from before it was enrolled for about six.
eventually() {
  for _ in {1..48}; do
    "$@" && return
    sleep 10
  done
  return 1
}

# json <python expression>: test the JSON on stdin, which is available as d
json() { python3 -c "import json, sys; d = json.load(sys.stdin); sys.exit(not ($1))"; }

# Without the CA, curl must refuse the certificate with exit code 60.
certificate_needs_our_ca() {
  curl --silent --max-time 20 --output /dev/null "$1"
  [[ "$?" -eq 60 ]]
}

port_is_closed() { ! timeout 3 bash -c "</dev/tcp/${IP}/$1"; }

es_rejects_anonymous() { [[ "$(status_without_login "${ES}")" == 401 ]]; }
kibana_rejects_anonymous() { [[ "$(status_without_login "${KIBANA}/api/fleet/agents")" == 401 ]]; }

# Yellow means that copies of the data have no second server to live on, which is
# normal with one server. Red means that data is missing.
es_is_healthy() { get "${ES}/_cluster/health" | json 'd["status"] in ("green", "yellow")'; }
es_has_basic_license() { get "${ES}/_license" | json 'd["license"]["type"] == "basic"'; }

kibana_is_available() {
  get "${KIBANA}/api/status" | json 'd["status"]["overall"]["level"] == "available"'
}

# Kibana only turns the detection engine on if it has a stable encryption key.
detections_are_ready() {
  get "${KIBANA}/api/detection_engine/privileges" | json 'd["has_encryption_key"] and d["is_authenticated"]'
}

same_versions() {
  local es kibana agent
  es="$(get "${ES}" | python3 -c 'import json, sys; print(json.load(sys.stdin)["version"]["number"])')"
  kibana="$(get "${KIBANA}/api/status" | python3 -c 'import json, sys; print(json.load(sys.stdin)["version"]["number"])')"
  agent="$(get "${KIBANA}/api/fleet/agents" | python3 -c 'import json, sys; print([a for a in json.load(sys.stdin)["items"] if a["policy_id"] == "fleet-server-policy"][0]["agent"]["version"])')"
  [[ -n "${es}" && "${es}" == "${kibana}" && "${es}" == "${agent}" ]]
}

fleet_server_is_healthy() { get "${FLEET}/api/status" | json 'd["status"] == "HEALTHY"'; }
fleet_agent_is_online() {
  get "${KIBANA}/api/fleet/agents" | json '[a["status"] for a in d["items"] if a["policy_id"] == "fleet-server-policy"] == ["online"]'
}

# recent <index pattern>: is there any event from the last ten minutes?
recent() {
  get "${ES}/$1/_count?q=@timestamp:%5Bnow-10m%20TO%20now%5D" | json 'd["count"] > 0'
}

# The second run of a good playbook finds nothing left to do.
playbook_changes_nothing() {
  local recap
  recap="$(ansible-playbook elastic.yml | grep -E '^csn-elastic +:')" || return 1
  [[ "${recap}" == *"changed=0 "* && "${recap}" == *"unreachable=0 "* && "${recap}" == *"failed=0 "* ]]
}

echo "== Certificates =="
check "Elasticsearch's certificate is signed by our CA" eventually get "${ES}"
check "Kibana's certificate is signed by our CA" eventually get "${KIBANA}/api/status"
check "Fleet Server's certificate is signed by our CA" eventually get "${FLEET}/api/status"
check "a computer without our CA does not trust them" certificate_needs_our_ca "${ES}"

echo "== Elasticsearch =="
check "it is healthy" es_is_healthy
check "it refuses requests without a login" es_rejects_anonymous
check "it uses the free Basic license" es_has_basic_license
check "its server-to-server port 9300 is not reachable" port_is_closed 9300

echo "== Kibana =="
check "it is available" kibana_is_available
check "it refuses requests without a login" kibana_rejects_anonymous
check "the detection engine is ready" detections_are_ready

# This also logs in to the VM and uses sudo, which puts fresh lines in its logs
# for the last check below.
echo "== Ansible =="
check "running the playbook again changes nothing" playbook_changes_nothing

echo "== Fleet (after an install, this part can take a few minutes) =="
check "Fleet Server is healthy" fleet_server_is_healthy
check "the VM's own agent is online" eventually fleet_agent_is_online
check "all three run the same version" same_versions
check "the VM's metrics are arriving" eventually recent "metrics-system.*"
check "the VM's login records are arriving" eventually recent "logs-system.auth-*"

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
