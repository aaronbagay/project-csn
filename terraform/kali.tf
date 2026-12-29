# kali.tf: the attacker VM.
#
# Run scripts/prepare-kali.sh first. This file only builds a Kali system that
# you can log in to over SSH. Ansible installs the tools on it afterwards.

# The system disk: Kali's cloud image, which is Kali already installed, without
# a desktop.
resource "libvirt_volume" "kali_disk" {
  name = "kali.qcow2"
  pool = libvirt_pool.csn.name # the pool from opnsense.tf

  target = {
    format = {
      type = "qcow2"
    }
  }

  create = {
    content = {
      # The folder is set in opnsense.tf. All prepare scripts write to it.
      url = "${local.opnsense_files}/kali.qcow2"
    }
  }
}

# The CD that cloud-init reads at first boot, as for the Elastic VM. Its
# settings are in cloud-init/kali/.
resource "libvirt_volume" "kali_seed" {
  name = "kali-seed.iso"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/kali-seed.iso"
    }
  }
}

resource "libvirt_domain" "kali" {
  name        = "csn-kali"
  type        = "kvm"
  memory      = 4
  memory_unit = "GiB"
  vcpu        = 2
  autostart   = false # lab VMs only run when you start them

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
    boot_devices = [{ dev = "hd" }]
  }

  # ACPI is how `virsh shutdown` asks the VM to shut down cleanly.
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
            file = libvirt_volume.kali_disk.path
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
            file = libvirt_volume.kali_seed.path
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

    # One card, on the attacker network only. Everything Kali sends to another
    # network goes through OPNsense, which lets it reach victims and nothing
    # else. A second card on management would be a way around the firewall.
    interfaces = [
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.attacker.name } }
      }
    ]

    # A plain virtual graphics card. No window shows it, but Kali's boot loader
    # asks for one, and the VM hangs at "Loading Linux" without it.
    videos = [
      {
        model = {
          type = "vga"
        }
      }
    ]

    # The serial port that `virsh console csn-kali` connects to.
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
