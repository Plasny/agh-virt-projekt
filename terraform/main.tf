terraform {
  required_version = ">= 1.3.0"

  required_providers {
    vsphere = {
      source  = "hashicorp/vsphere"
      version = ">= 2.4.0, < 3.0.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0.0, < 5.0.0"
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

data "vsphere_datastore" "this" {
  name          = var.datastore
  datacenter_id = data.vsphere_datacenter.this.id
}

data "vsphere_network" "this" {
  name          = var.network
  datacenter_id = data.vsphere_datacenter.this.id
}

resource "tls_private_key" "ansible" {
  algorithm = "ED25519"
}

resource "random_password" "vrrp" {
  count   = var.vrrp_password == null ? 1 : 0
  length  = 8
  special = false
}

resource "local_sensitive_file" "ansible_key" {
  filename        = "${path.module}/../ansible/id_ed25519"
  content         = tls_private_key.ansible.private_key_openssh
  file_permission = "0600"
}

resource "local_file" "preseed" {
  filename = "${path.module}/.preseed.cfg"
  content  = <<-EOT
    d-i debian-installer/locale string en_US.UTF-8
    d-i keyboard-configuration/xkb-keymap select us
    d-i netcfg/choose_interface select auto
    d-i netcfg/get_hostname string debian
    d-i netcfg/get_domain string localdomain
    d-i mirror/country string manual
    d-i mirror/http/hostname string deb.debian.org
    d-i mirror/http/directory string /debian
    d-i mirror/http/proxy string
    d-i clock-setup/utc boolean true
    d-i time/zone string UTC
    d-i partman-auto/method string regular
    d-i partman-auto/choose_recipe select atomic
    d-i partman-partitioning/confirm_write_new_label boolean true
    d-i partman/choose_partition select finish
    d-i partman/confirm boolean true
    d-i partman/confirm_nooverwrite boolean true
    d-i passwd/root-login boolean false
    d-i passwd/user-fullname string Debian
    d-i passwd/username string debian
    d-i passwd/user-password-crypted password !
    tasksel tasksel/first multiselect standard, ssh-server
    d-i pkgsel/include string openssh-server open-vm-tools sudo python3
    d-i grub-installer/only_debian boolean true
    d-i grub-installer/bootdev string default
    d-i finish-install/reboot_in_progress note
    d-i preseed/late_command string \
      in-target sh -c 'mkdir -p /home/debian/.ssh && chmod 700 /home/debian/.ssh && echo "${trimspace(tls_private_key.ansible.public_key_openssh)}" > /home/debian/.ssh/authorized_keys && chmod 600 /home/debian/.ssh/authorized_keys && chown -R debian:debian /home/debian/.ssh && echo "debian ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/debian && chmod 440 /etc/sudoers.d/debian'
  EOT
}

locals {
  resource_pool_id = var.cluster != null ? data.vsphere_compute_cluster.this[0].resource_pool_id : data.vsphere_host.this[0].resource_pool_id
  preseed_iso_path = "${path.module}/debian-preseed.iso"
  vrrp_password    = coalesce(var.vrrp_password, try(random_password.vrrp[0].result, null))
}

resource "terraform_data" "preseed_iso" {
  triggers_replace = [var.iso_path, local_file.preseed.content_sha256]

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      TMP=$(mktemp -d)
      trap 'rm -rf "$TMP"' EXIT

      ISO_FILES=$(xorriso -indev "${var.iso_path}" -find / -type f 2>/dev/null)
      INITRD_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(install\.amd/)?initrd\.gz'?$" | tr -d "'" | head -n1)
      ISOLINUX_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?isolinux\.cfg'?$" | tr -d "'" | head -n1)
      TXT_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?txt\.cfg'?$" | tr -d "'" | head -n1)
      GRUB_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/boot/grub/grub\.cfg'?$" | tr -d "'" | head -n1)

      xorriso -osirrox on -indev "${var.iso_path}" \
        -extract "$INITRD_ISO" "$TMP/initrd.gz" \
        -extract "$ISOLINUX_ISO" "$TMP/isolinux.cfg" \
        -extract "$TXT_ISO" "$TMP/txt.cfg" \
        -extract "$GRUB_ISO" "$TMP/grub.cfg"
      chmod u+w "$TMP"/*

      cp "${local_file.preseed.filename}" "$TMP/preseed.cfg"
      (cd "$TMP" && echo preseed.cfg | cpio -H newc -o --quiet | gzip -c >> "$TMP/initrd.gz")

      sed -i.bak 's/^timeout .*/timeout 10/' "$TMP/isolinux.cfg"
      sed -i.bak 's|---|auto=true priority=critical ---|' "$TMP/txt.cfg"
      sed -i.bak 's|set timeout=.*|set timeout=1|; s|vmlinuz.*|& auto=true priority=critical|' "$TMP/grub.cfg"

      xorriso -indev "${var.iso_path}" -outdev "${local.preseed_iso_path}" -boot_image any replay \
        -map "$TMP/initrd.gz" "$INITRD_ISO" \
        -map "$TMP/isolinux.cfg" "$ISOLINUX_ISO" \
        -map "$TMP/txt.cfg" "$TXT_ISO" \
        -map "$TMP/grub.cfg" "$GRUB_ISO"
    EOT
  }
}

resource "vsphere_file" "debian_iso" {
  datacenter         = var.datacenter
  datastore          = var.datastore
  source_file        = local.preseed_iso_path
  destination_file   = "iso/${var.name_prefix}-debian-preseed.iso"
  create_directories = true
  depends_on         = [terraform_data.preseed_iso]

  lifecycle {
    prevent_destroy = true
  }
}

resource "vsphere_file" "static_index" {
  datacenter         = var.datacenter
  datastore          = var.datastore
  source_file        = "${path.module}/../static/index.html"
  destination_file   = "${var.nfs_subdir}/index.html"
  create_directories = true
}

resource "vsphere_virtual_machine" "node" {
  count = 2

  name                       = format("%s-%02d", var.name_prefix, count.index + 1)
  resource_pool_id           = local.resource_pool_id
  datastore_id               = data.vsphere_datastore.this.id
  num_cpus                   = var.cpus
  memory                     = var.memory_mb
  guest_id                   = "debian11_64Guest"
  scsi_type                  = "pvscsi"
  firmware                   = "bios"
  wait_for_guest_net_timeout = 15
  wait_for_guest_ip_timeout  = 15

  network_interface {
    network_id   = data.vsphere_network.this.id
    adapter_type = "vmxnet3"
  }

  disk {
    label            = "disk0"
    size             = var.disk_size_gb
    thin_provisioned = true
  }

  cdrom {
    datastore_id = data.vsphere_datastore.this.id
    path         = vsphere_file.debian_iso.destination_file
  }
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

  depends_on = [local_sensitive_file.ansible_key]
}
