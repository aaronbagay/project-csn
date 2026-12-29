# win11.tf: the Windows 11 victim.
#
# Run scripts/prepare-win11.sh first. Windows then installs itself, following
# windows/autounattend.xml, and ends up as a PC that you can log in to over SSH.
# Ansible adds Sysmon and the other lab software afterwards.

# The system disk. Unlike the other VMs there is no ready-made image, so it
# starts empty. The file only takes up the space that Windows really uses.
resource "libvirt_volume" "win11_disk" {
  name          = "win11.qcow2"
  pool          = libvirt_pool.csn.name # the pool from opnsense.tf
  capacity      = 80
  capacity_unit = "GiB"

  target = {
    format = {
      type = "qcow2"
    }
  }
}

# Microsoft's installation disc, about 8 GB.
resource "libvirt_volume" "win11_iso" {
  name = "win11.iso"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      # The folder is set in opnsense.tf. All prepare scripts write to it.
      url = "${local.opnsense_files}/win11.iso"
    }
  }
}

# A small second CD with the answer file, our setup script, the SSH server and
# your public key. Windows Setup looks for autounattend.xml on every drive.
resource "libvirt_volume" "win11_seed" {
  name = "win11-seed.iso"
  pool = libvirt_pool.csn.name

  target = {
    format = {
      type = "iso"
    }
  }

  create = {
    content = {
      url = "${local.opnsense_files}/win11-seed.iso"
    }
  }
}

resource "libvirt_domain" "win11" {
  name        = "csn-win11"
  type        = "kvm"
  memory      = 6
  memory_unit = "GiB"
  vcpu        = 4
  autostart   = false # lab VMs only run when you start them

  # Windows 11 requires UEFI with Secure Boot. "enrolled-keys" means that
  # Microsoft's keys are already in the firmware, so it trusts Windows.
  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
    firmware     = "efi"
    firmware_info = {
      features = [
        # Keep this order. libvirt sorts them by name, and the provider reports
        # an error if it gets them back in another order than written here.
        { name = "enrolled-keys", enabled = "yes" },
        { name = "secure-boot", enabled = "yes" },
      ]
    }
  }

  features = {
    # ACPI is how `virsh shutdown` asks the VM to shut down cleanly.
    acpi = true
    # Protects the Secure Boot settings from the system running in the VM.
    smm = { state = "on" }
    # Windows knows when it runs in Microsoft's own Hyper-V, and then wastes less
    # CPU time. KVM can offer it the same shortcuts.
    hyper_v = {
      relaxed   = { state = "on" }
      vapic     = { state = "on" }
      spinlocks = { state = "on", retries = 8191 }
      vp_index  = { state = "on" }
      runtime   = { state = "on" }
      synic     = { state = "on" }
      stimer    = { state = "on" }
    }
  }

  # Windows 11 uses at most two processor sockets. Without a topology, the VM
  # would get four sockets with one core each, and Windows would ignore two.
  cpu = {
    mode = "host-passthrough"
    topology = {
      sockets = 1
      cores   = 4
      threads = 1
    }
  }

  # Windows expects the PC's hardware clock to be in local time, while Linux
  # expects UTC. With the wrong one, every event is hours off.
  clock = {
    offset = "localtime"
    timer = [
      { name = "rtc", tick_policy = "catchup" },
      { name = "pit", tick_policy = "delay" },
      { name = "hpet", present = "no" },
      { name = "hypervclock", present = "yes" },
    ]
  }

  devices = {
    # Boot order: the disk first, then the installation disc. The empty disk can't
    # start, so the first boot falls through to the disc. Later boots use the disk.
    #
    # The disks use SATA and the network card is an Intel model, because Windows
    # has drivers for both. The faster virtio kind needs extra drivers in Setup.
    disks = [
      {
        source = {
          file = {
            file = libvirt_volume.win11_disk.path
          }
        }
        target = {
          dev = "sda"
          bus = "sata"
        }
        driver = {
          name = "qemu"
          type = "qcow2"
        }
        boot = { order = 1 }
      },
      {
        device = "cdrom"
        source = {
          file = {
            file = libvirt_volume.win11_iso.path
          }
        }
        target = {
          dev = "sdb"
          bus = "sata"
        }
        driver = {
          name = "qemu"
          type = "raw"
        }
        read_only = true
        boot      = { order = 2 }
      },
      {
        device = "cdrom"
        source = {
          file = {
            file = libvirt_volume.win11_seed.path
          }
        }
        target = {
          dev = "sdc"
          bus = "sata"
        }
        driver = {
          name = "qemu"
          type = "raw"
        }
        read_only = true
      }
    ]

    # One card, on the victim network only.
    interfaces = [
      {
        model  = { type = "e1000e" }
        source = { network = { network = libvirt_network.victim.name } }
      }
    ]

    # Windows 11 requires a TPM 2.0 chip. swtpm on this host emulates one.
    tpms = [
      {
        model = "tpm-crb"
        backend = {
          emulator = {
            version = "2.0"
          }
        }
      }
    ]

    # A screen, which virt-manager and virt-viewer can show. VNC has no shared
    # clipboard or folders here, and only this host can connect to it.
    graphics = [
      {
        vnc = {
          auto_port = true
          listen    = "127.0.0.1"
        }
      }
    ]
    videos = [
      {
        model = {
          type = "vga"
        }
      }
    ]

    # A tablet reports exact positions, so the mouse pointer follows yours.
    inputs = [
      {
        type = "tablet"
        bus  = "usb"
      }
    ]
  }
}
