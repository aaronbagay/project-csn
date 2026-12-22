resource "libvirt_volume" "elastic_disk" {
  name = "elastic.qcow2"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "qcow2"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/elastic.qcow2"
    }
  }
}

resource "libvirt_volume" "elastic_seed" {
  name = "elastic.seed.iso"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/elastic-seed.iso"
    }
  }
}

resource "libvirt_domain" "elastic" {
  name        = "csn-elastic"
  type        = "kvm"
  memory      = 10
  memory_unit = "GiB"
  vcpu        = 4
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
            file = libvirt_volume.elastic_disk.path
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
            file = libvirt_volume.elastic_seed.path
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
        source = { network = { network = libvirt_network.management.name } }
      }
    ]

    consoles = [
      {
        target = {
          type = "serial"
          port = "0"
        }
      }
    ]
  }
}
