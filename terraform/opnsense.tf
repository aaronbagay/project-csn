locals {
  opnsense_files = pathexpand("~/.cache/project-csn")
}

resource "libvirt_pool" "csn" {
  name = "csn"
  type = "dir"

  target = {
    path = "/var/lib/libvirt/images/csn"
  }
}

resource "libvirt_volume" "opnsense_disk" {
  name = "opnsense.qcow2"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "qcow2"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/opnsense.qcow2"
    }
  }
}

resource "libvirt_volume" "opnsense_config" {
  name = "opnsense-config.iso"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/opnsense-config.iso"
    }
  }
}

resource "libvirt_domain" "opnsense" {
  name        = "csn-opnsense"
  type        = "kvm"
  memory      = 2
  memory_unit = "GiB"
  vcpu        = 2
  autostart   = false

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
    boot_devices = [{ dev = "hd" }]
  }

  features = {
    acpi = true
  }

  cpu = {
    mode = "host-passthrough"
  }

  devices = {
    disks = [
      {
        source = {
          file = {
            file = libvirt_volume.opnsense_disk.path
          }
        }
        target = {
          dev = "vda"
          bus = "virtio"
        }
        driver = {
          name = "qemu"
          type = "qcow2"
        }
      },
      {
        device = "cdrom"
        source = {
          file = {
            file = libvirt_volume.opnsense_config.path
          }
        }
        target = {
          dev = "sda"
          bus = "sata"
        }
        driver = {
          name = "qemu"
          type = "raw"
        }
        read_only = true
      }
    ]
    interfaces = [
      {
        model  = { type = "virtio" }
        source = { network = { network = "default" } }
      },
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.management.name } }
      },
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.victim.name } }
      },
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.attacker.name } }
      }
    ]

    consoles = [
      {
        target = {
          type = "serial"
          port = 0
        }
      }
    ]
  }
}
