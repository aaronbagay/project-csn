# networks.tf: three isolated lab networks.
#
#   Network      Subnet          OPNsense      This host
#   management   10.10.10.0/24   10.10.10.1    10.10.10.254
#   victim       10.10.20.0/24   10.10.20.1    none
#   attacker     10.10.30.0/24   10.10.30.1    none
#
# libvirt creates a Linux bridge, a virtual switch, for each network. The
# OPNsense VM will have one network card on each switch and will be the only
# router between them. Its .1 addresses are set inside OPNsense, not here.
#
# None of these networks has a "forward" argument. In libvirt, leaving it out
# is what makes a network isolated: no NAT and no route to the home LAN.

# resource "<type>" "<local name>": other code refers to this network as
# libvirt_network.management.
resource "libvirt_network" "management" {
  # The name libvirt uses, as shown by `virsh net-list`.
  name = "csn-management"

  # Start the network when the host boots. An idle switch costs nothing, and a
  # VM cannot start while its network is down. The VMs will not autostart.
  autostart = true

  # The name of the bridge on the host, as shown by `ip link`. Linux allows at
  # most 15 characters. Without this, libvirt picks a name such as virbr1.
  bridge = {
    name = "csn-mgmt"
  }

  # Turn off libvirt's DNS server, because OPNsense will provide DNS.
  # This is the string "no", not false: the provider copies libvirt's XML,
  # where the setting is written enable='no'.
  dns = {
    enable = "no"
  }

  # The host's own address on this network, so its browser can reach Kibana.
  # "ips" is a list, hence the [ ], because a network can have several addresses.
  # There is no "dhcp" argument inside, so libvirt hands out no addresses.
  ips = [
    {
      address = "10.10.10.254"
      prefix  = 24 # the /24, the same as netmask 255.255.255.0
    }
  ]

  # The host has no address on the attacker and victim networks, so tell it the way
  # there: through OPNsense. libvirt adds these routes to the host whenever it
  # starts the network. Without them, you could not log in to those VMs from here.
  routes = [
    {
      address = "10.10.30.0" # attacker
      prefix  = 24
      gateway = "10.10.10.1"
    },
    {
      address = "10.10.20.0" # victim
      prefix  = 24
      gateway = "10.10.10.1"
    }
  ]
}

# The next two networks have no "ips", so the host has no address on them.
# VMs there have no host address to talk to directly, so anything they send to
# the host has to go through OPNsense, where a firewall rule can block it.
# libvirt runs no DNS or DHCP on a network without an address, so there is no
# "dns" argument to turn off either.

resource "libvirt_network" "victim" {
  name      = "csn-victim"
  autostart = true

  bridge = {
    name = "csn-victim"
  }
}

resource "libvirt_network" "attacker" {
  name      = "csn-attacker"
  autostart = true

  bridge = {
    name = "csn-attacker"
  }
}
