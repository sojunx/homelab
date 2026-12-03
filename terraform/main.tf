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

# Shared settings
locals {
  node_name      = "proxmox"
  datastore_id   = "local-lvm"
  bridge         = "vmbr0"
  gateway        = "192.168.1.1"
  template_vm_id = 9000
  ssh_keys       = [trimspace(file("~/.ssh/id_ed25519_cloud.pub"))]

  # VMs cloned from the cloud-init template.
  # Host: 6 cores / ~16 GB RAM. Memory stays under the physical total (no overcommit);
  # CPU is shared, so cores may add up past 6. Disks can only grow, never shrink.
  # Memory total 4+3+2+4 = 13 GB of ~16 GB, ~2.5 GB left for the Proxmox host.
  vms = {
    production = { vm_id = 101, cores = 2, memory = 4096, disk = 20, ip = "192.168.1.201/24" }
    staging    = { vm_id = 102, cores = 2, memory = 3072, disk = 20, ip = "192.168.1.202/24" }
    # Postgres (Docker) only, for the pickrr dev DB on the LAN.
    custom = { vm_id = 103, cores = 2, memory = 2048, disk = 40, ip = "192.168.1.203/24" }
    # Self-contained Plane (own Postgres/Valkey/RabbitMQ/MinIO) behind Traefik + Cloudflare Tunnel.
    plane = { vm_id = 104, cores = 2, memory = 4096, disk = 20, ip = "192.168.1.204/24" }
  }
}

# Define VMs
resource "proxmox_virtual_environment_vm" "vm" {
  for_each = local.vms

  name      = each.key
  node_name = local.node_name
  vm_id     = each.value.vm_id

  clone {
    vm_id = local.template_vm_id
  }

  agent {
    enabled = false
  }

  # "host" passes the real CPU through: images like MinIO and sharp need x86-64-v2,
  # which the default qemu64 lacks. Fine on a single node (no live migration).
  cpu {
    cores = each.value.cores
    type  = "host"
  }

  # floating = dedicated adds the balloon device without shrinking the VM: the guest hands
  # free/cache pages back to Proxmox (free page reporting), which then shows real usage.
  memory {
    dedicated = each.value.memory
    floating  = each.value.memory
  }

  disk {
    datastore_id = local.datastore_id
    interface    = "scsi0"
    size         = each.value.disk
  }

  network_device {
    bridge = local.bridge
  }

  initialization {
    ip_config {
      ipv4 {
        address = each.value.ip
        gateway = local.gateway
      }
    }

    user_account {
      username = "dev"
      keys     = local.ssh_keys
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Keep existing VMs in state after switching to for_each (no recreate)
moved {
  from = proxmox_virtual_environment_vm.production
  to   = proxmox_virtual_environment_vm.vm["production"]
}

moved {
  from = proxmox_virtual_environment_vm.staging
  to   = proxmox_virtual_environment_vm.vm["staging"]
}
