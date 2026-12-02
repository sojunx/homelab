# Define providers
terraform {
  required_providers {
    proxmox = {
      source = "bpg/proxmox"
    }
  }
}

# How to connect to provider
provider "proxmox" {
  endpoint = var.pm_endpoint
  api_token = var.pm_api_token
  insecure = true
}

# Define VM "production"
resource "proxmox_virtual_environment_vm" "production" {
  name = "production"
  node_name = "proxmox"
  vm_id = 101

  clone {
    vm_id = 9000
  }

  agent {
    enabled = false
  }

  cpu {
    cores = 2
  }

  memory {
    dedicated = 4096
  }

  disk {
    datastore_id = "local-lvm"
    interface = "scsi0"
    size = 20
  }

  network_device {
    bridge = "vmbr0"
  }

  initialization {
    ip_config {
      ipv4 {
        address = "192.168.1.201/24"
        gateway = "192.168.1.1"
      }
    }

    user_account {
      username = "dev"
      keys = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]
    }
  }
}

# Define VM "staging"
resource "proxmox_virtual_environment_vm" "staging" {
  name = "staging"
  node_name = "proxmox"
  vm_id = 102

  clone {
    vm_id = 9000
  }

  agent {
    enabled = false
  }

  cpu {
    cores = 2
  }

  memory {
    dedicated = 4096
  }

  disk {
    datastore_id = "local-lvm"
    interface = "scsi0"
    size = 20
  }

  network_device {
    bridge = "vmbr0"
  }

  initialization {
    ip_config {
      ipv4 {
        address = "192.168.1.202/24"
        gateway = "192.168.1.1"
      }
    }

    user_account {
      username = "dev"
      keys = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]
    }
  }
}

output "production_ip" {
  value = "192.168.1.201"
}

output "staging_ip" {
  value = "192.168.1.202"
}
