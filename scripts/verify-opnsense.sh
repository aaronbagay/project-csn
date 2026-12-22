#!/usr/bin/env bash
# Verify the OPNsense VM and its firewall rules. Start the VM first.
# Prints PASS / FAIL for each check. Exits non-zero if any check FAILs.
#
# To test the rules without any other VMs, it plugs three temporary test clients
# into the lab networks. Each is a network namespace: a separate, empty network
# stack inside this host's kernel. That needs sudo. They are removed at the end.
set -uo pipefail

export LIBVIRT_DEFAULT_URI="qemu:///system"
TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"
VM="csn-opnsense"
PORT=4444 # each test client runs a small web server on this port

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

# The networks in card order: vtnet0, vtnet1, vtnet2, vtnet3.
vm_networks_in_order() {
  local nets
  nets="$(virsh domiflist "${VM}" | awk '$2 == "network" {print $3}' | paste -sd ' ')"
  [[ "${nets}" == "default csn-management csn-victim csn-attacker" ]]
}

plan_is_clean() { terraform -chdir="${TF_DIR}" plan -input=false -detailed-exitcode; }

# in_client <client> <command...>: run a command inside a test client
in_client() {
  local name="$1"
  shift
  sudo ip netns exec "csn-test-${name}" "$@"
}

# add_client <client> <bridge> <network prefix, such as 10.10.20>
add_client() {
  local name="$1" bridge="$2" prefix="$3" ns="csn-test-$1"
  sudo ip netns add "${ns}" || return 1
  # A veth pair is a virtual cable. One end goes in the lab switch, and the
  # other becomes eth0 inside the client.
  # The hardware address is fixed (10.10.20 gives 02:00:00:10:10:20). OPNsense
  # remembers it for 20 minutes, so a random one would break the next run.
  sudo ip link add "csnt-${name}" type veth \
    peer name eth0 address "02:00:00:${prefix//./:}" netns "${ns}" || return 1
  sudo ip link set "csnt-${name}" master "${bridge}" up || return 1
  in_client "${name}" ip link set lo up
  in_client "${name}" ip link set eth0 up
  in_client "${name}" ip addr add "${prefix}.250/24" dev eth0
  in_client "${name}" ip route add default via "${prefix}.1"
  # The folder does not exist on purpose, so the server has no files to share.
  in_client "${name}" python3 -m http.server "${PORT}" --directory /nonexistent >/dev/null 2>&1 &
}

remove_clients() {
  local name ns
  for name in mgmt victim attacker; do
    ns="csn-test-${name}"
    # Only touch namespaces that exist, and only processes inside them.
    [[ -e "/run/netns/${ns}" ]] || continue
    sudo ip netns pids "${ns}" | xargs -r sudo kill
    sudo ip netns delete "${ns}" # this removes its end of the cable too
  done
}

# connects <client> <address> <port>: can this client open a TCP connection?
# bash opens one itself when a command reads from /dev/tcp/<address>/<port>.
connects() { in_client "$1" timeout 3 bash -c "</dev/tcp/$2/$3"; }

# blocked: the opposite, but it must be a timeout (exit code 124). OPNsense drops
# packets silently, so "refused" would mean that the packet got through.
blocked() {
  connects "$@"
  [[ "$?" -eq 124 ]]
}

# dhcp_offers <client> <network prefix> <expected DNS server>
# Broadcasts a DHCP "discover" and checks the offer, without taking the address.
dhcp_offers() {
  in_client "$1" python3 - "$2" "$3" <<'PYTHON'
import os, socket, struct, sys

prefix, expected_dns = sys.argv[1], sys.argv[2]
xid = os.urandom(4)  # a random number that ties the reply to our request
mac = bytes.fromhex(open("/sys/class/net/eth0/address").read().strip().replace(":", ""))

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, b"eth0")
s.bind(("", 68))
s.settimeout(5)

# Fixed header, then options: 53=1 is "discover", 55 asks for router and DNS.
# Flag 0x8000 asks for a broadcast reply, since we don't own the address yet.
header = struct.pack("!4B4s2H16x16s192x", 1, 1, 6, 0, xid, 0, 0x8000, mac)
options = b"\x63\x82\x53\x63" + b"\x35\x01\x01" + b"\x37\x02\x03\x06" + b"\xff"

# UDP can lose a packet, so ask up to three times, as a real client would.
reply = b""
for _ in range(3):
    s.sendto(header + options, ("255.255.255.255", 67))
    try:
        while reply[4:8] != xid:
            reply = s.recv(2048)
        break
    except TimeoutError:
        continue
if not reply:
    sys.exit("no DHCP offer")

offered = socket.inet_ntoa(reply[16:20])
found, i = {}, 240
while reply[i] != 255:
    found[reply[i]] = reply[i + 2 : i + 2 + reply[i + 1]]
    i += 2 + reply[i + 1]
router, dns = (socket.inet_ntoa(found[code][:4]) for code in (3, 6))
in_range = offered.startswith(prefix + ".") and 100 <= int(offered.split(".")[3]) <= 199
sys.exit(not (in_range and router == prefix + ".1" and dns == expected_dns))
PYTHON
}

resolves() { [[ -n "$(in_client "$1" dig +short +time=3 +tries=2 "@$2" "$3" A)" ]]; }

echo "== VM =="
check "${VM} is running" vm_is_running
check "${VM} does not start with the host" vm_autostart_is_off
check "network cards are in the order config.xml expects" vm_networks_in_order
check "terraform plan shows no changes" plan_is_clean
check "this host can open the web GUI at https://10.10.10.1" \
  curl --insecure --silent --fail --max-time 10 https://10.10.10.1/

# Without a running VM, every "blocked" check would pass for the wrong reason.
if ! vm_is_running; then
  echo
  echo "Start it with: virsh -c qemu:///system start ${VM}"
  exit 1
fi

sudo -v || exit 1 # ask for the sudo password once, before the checks
trap remove_clients EXIT
remove_clients # in case an earlier run was killed half way
add_client mgmt csn-mgmt 10.10.10 || exit 1
add_client victim csn-victim 10.10.20 || exit 1
add_client attacker csn-attacker 10.10.30 || exit 1
sleep 2 # let the web servers start

echo "== DHCP and DNS =="
check "management gets an address, with OPNsense as DNS" dhcp_offers mgmt 10.10.10 10.10.10.1
check "victim gets an address, with Quad9 as DNS" dhcp_offers victim 10.10.20 9.9.9.9
check "attacker gets an address, with Quad9 as DNS" dhcp_offers attacker 10.10.30 9.9.9.9
check "management can look up an internet name" resolves mgmt 10.10.10.1 opnsense.org

echo "== Allowed traffic =="
check "attacker -> victim" connects attacker 10.10.20.250 "${PORT}"
check "victim -> attacker" connects victim 10.10.30.250 "${PORT}"
check "management -> victim" connects mgmt 10.10.20.250 "${PORT}"
check "management -> attacker" connects mgmt 10.10.30.250 "${PORT}"
check "management -> internet" connects mgmt 9.9.9.9 53

# 192.168.122.1 is this host on libvirt's default network. Its DNS server
# listens there, so a missing block would show up as a connection.
echo "== Blocked traffic =="
check "this host listens on 192.168.122.1:53 (makes the next checks meaningful)" \
  timeout 3 bash -c "</dev/tcp/192.168.122.1/53"
check "management -> this host and home LAN is blocked" blocked mgmt 192.168.122.1 53
for client in victim attacker; do
  check "${client} -> management is blocked" blocked "${client}" 10.10.10.250 "${PORT}"
  check "${client} -> OPNsense web GUI is blocked" blocked "${client}" 10.10.10.1 443
  check "${client} -> this host and home LAN is blocked" blocked "${client}" 192.168.122.1 53
  check "${client} -> internet is blocked (the switch is off)" blocked "${client}" 9.9.9.9 53
done

echo
echo "${fails} failed"
[[ "${fails}" -eq 0 ]]
