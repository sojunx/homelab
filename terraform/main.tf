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
  endpoint  = var.pm_endpoint
  api_token = var.pm_api_token
  insecure  = true
}


# Define VM "production"
resource "proxmox_virtual_environment_vm" "production" {
  name      = "production"
  node_name = "proxmox"
  vm_id     = 101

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
    dedicated = 6144
  }

  disk {
    datastore_id = "local-lvm"
    interface    = "scsi0"
    size         = 20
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
      keys     = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]
    }
  }


  lifecycle {
    prevent_destroy = true
  }
}

# Define VM "staging"
resource "proxmox_virtual_environment_vm" "staging" {
  name      = "staging"
  node_name = "proxmox"
  vm_id     = 102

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
    dedicated = 6144
  }

  disk {
    datastore_id = "local-lvm"
    interface    = "scsi0"
    size         = 20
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
      keys     = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Debian 13 LXC template (amd64)
resource "proxmox_download_file" "debian_13_lxc" {
  content_type = "vztmpl"
  datastore_id = "local"
  node_name    = "proxmox"
  url          = "http://download.proxmox.com/images/system/debian-13-standard_13.6-1_amd64.tar.zst"
}

# Define container "postgres"
resource "proxmox_virtual_environment_container" "postgres" {
  node_name     = "proxmox"
  vm_id         = 103
  unprivileged  = true
  started       = true
  start_on_boot = true

  operating_system {
    template_file_id = proxmox_download_file.debian_13_lxc.id
    type             = "debian"
  }

  cpu {
    architecture = "amd64"
    cores        = 1
  }

  memory {
    dedicated = 1024
  }

  disk {
    datastore_id = "local-lvm"
    size         = 8
  }

  network_interface {
    name   = "eth0"
    bridge = "vmbr0"
  }

  initialization {
    ip_config {
      ipv4 {
        address = "192.168.1.203/24"
        gateway = "192.168.1.1"
      }
    }

    # LXC has no custom user here; the key is installed for root
    user_account {
      keys = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]
    }
  }

  features {
    nesting = true
  }

  lifecycle {
    prevent_destroy = true
  }
}
