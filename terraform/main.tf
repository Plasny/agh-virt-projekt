terraform {
  required_version = ">= 1.3.0"

  required_providers {
    vsphere = {
      source  = "hashicorp/vsphere"
      version = ">= 2.4.0, < 3.0.0"
    }
    local = {
      source  = "hashicorp/local"
      version = ">= 2.4.0, < 3.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.4.0, < 4.0.0"
    }
  }
}

provider "vsphere" {
  vsphere_server       = var.vsphere_server
  user                 = var.vsphere_user
  password             = var.vsphere_password
  allow_unverified_ssl = var.vsphere_allow_unverified_ssl
}

data "vsphere_datacenter" "this" {
  name = var.datacenter
}

data "vsphere_compute_cluster" "this" {
  count         = var.cluster != null ? 1 : 0
  name          = var.cluster
  datacenter_id = data.vsphere_datacenter.this.id
}

data "vsphere_host" "this" {
  count         = var.cluster == null ? 1 : 0
  name          = var.host
  datacenter_id = data.vsphere_datacenter.this.id
}

data "vsphere_datastore" "iso" {
  name          = var.iso_datastore
  datacenter_id = data.vsphere_datacenter.this.id
}

data "vsphere_datastore" "vm" {
  name          = coalesce(var.vm_datastore, var.iso_datastore)
  datacenter_id = data.vsphere_datacenter.this.id
}

data "vsphere_network" "this" {
  name          = var.network
  datacenter_id = data.vsphere_datacenter.this.id
}

resource "random_password" "vrrp" {
  count   = var.vrrp_password == null ? 1 : 0
  length  = 8
  special = false
}

locals {
  resource_pool_id = var.cluster != null ? data.vsphere_compute_cluster.this[0].resource_pool_id : data.vsphere_host.this[0].resource_pool_id
  vrrp_password    = coalesce(var.vrrp_password, try(random_password.vrrp[0].result, null))
}

resource "vsphere_virtual_machine" "template" {
  name                       = "${var.name_prefix}-template"
  resource_pool_id           = local.resource_pool_id
  datastore_id               = data.vsphere_datastore.vm.id
  num_cpus                   = var.cpus
  memory                     = var.memory_mb
  guest_id                   = "debian11_64Guest"
  scsi_type                  = "pvscsi"
  firmware                   = "bios"
  wait_for_guest_net_timeout = var.vm_wait_timeout_minutes
  wait_for_guest_ip_timeout  = var.vm_wait_timeout_minutes

  network_interface {
    network_id   = data.vsphere_network.this.id
    adapter_type = "vmxnet3"
  }

  disk {
    label            = "disk0"
    size             = var.disk_size_gb
    thin_provisioned = true
    datastore_id     = data.vsphere_datastore.vm.id
  }

  cdrom {
    datastore_id = data.vsphere_datastore.iso.id
    path         = "iso/${var.iso_name}"
  }
}

resource "vsphere_virtual_machine_snapshot" "template" {
  virtual_machine_uuid = vsphere_virtual_machine.template.id
  snapshot_name        = "base"
  description          = "Base preseeded Debian snapshot for cloning"
  memory               = false
  quiesce              = true
  remove_children      = false
  consolidate          = true
}

resource "vsphere_virtual_machine" "node" {
  count = 2

  name                       = format("%s-%02d", var.name_prefix, count.index + 1)
  resource_pool_id           = local.resource_pool_id
  datastore_id               = data.vsphere_datastore.vm.id
  num_cpus                   = var.cpus
  memory                     = var.memory_mb
  guest_id                   = vsphere_virtual_machine.template.guest_id
  scsi_type                  = vsphere_virtual_machine.template.scsi_type
  firmware                   = vsphere_virtual_machine.template.firmware
  wait_for_guest_net_timeout = var.vm_wait_timeout_minutes
  wait_for_guest_ip_timeout  = var.vm_wait_timeout_minutes

  network_interface {
    network_id   = data.vsphere_network.this.id
    adapter_type = vsphere_virtual_machine.template.network_interface[0].adapter_type
  }

  disk {
    label            = "disk0"
    size             = var.disk_size_gb
    thin_provisioned = true
    datastore_id     = data.vsphere_datastore.vm.id
  }

  cdrom {
    client_device = true
  }

  clone {
    template_uuid = vsphere_virtual_machine.template.id
    linked_clone  = var.linked_clone
    timeout       = var.vm_wait_timeout_minutes
  }

  depends_on = [vsphere_virtual_machine_snapshot.template]
}

resource "vsphere_compute_cluster_vm_anti_affinity_rule" "this" {
  count               = var.enable_anti_affinity && var.cluster != null ? 1 : 0
  name                = "${var.name_prefix}-anti-affinity"
  compute_cluster_id  = data.vsphere_compute_cluster.this[0].id
  virtual_machine_ids = vsphere_virtual_machine.node[*].id
  enabled             = true
}

resource "local_file" "ansible_inventory" {
  filename = "${path.module}/../ansible/inventory.ini"
  content  = <<-EOT
    [apache_nodes]
    ${vsphere_virtual_machine.node[0].name} ansible_host=${vsphere_virtual_machine.node[0].default_ip_address} vrrp_state=MASTER vrrp_priority=101 peer_ip=${vsphere_virtual_machine.node[1].default_ip_address}
    ${vsphere_virtual_machine.node[1].name} ansible_host=${vsphere_virtual_machine.node[1].default_ip_address} vrrp_state=BACKUP vrrp_priority=100 peer_ip=${vsphere_virtual_machine.node[0].default_ip_address}

    [apache_nodes:vars]
    ansible_user=debian
    ansible_ssh_private_key_file={{ inventory_dir }}/id_ed25519
    ansible_ssh_common_args=-o StrictHostKeyChecking=no
    vip_address=${var.vip}
    vip_cidr=${var.cidr_prefix}
    vrrp_router_id=${var.vrrp_router_id}
    vrrp_password=${local.vrrp_password}
    nfs_server=${var.nfs_server}
    nfs_export=${var.nfs_export}
    nfs_subdir=${var.nfs_subdir}
  EOT
}
