resource "libvirt_network" "management" {
  name      = "csn-management"
  autostart = true
  bridge = {
    name = "csn-mgmt"
  }
  dns = {
    enable = "no"
  }

  ips = [
    {
      address = "10.10.10.254"
      prefix  = 24
    }
  ]

  routes = [{
    address = "10.10.30.0"
    prefix  = 24
    gateway = "10.10.10.1"
  }]
}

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
