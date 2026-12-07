variable "vsphere_server" {
  type    = string
  default = null
}

variable "vsphere_user" {
  type    = string
  default = null
}

variable "vsphere_password" {
  type      = string
  default   = null
  sensitive = true
}

variable "vsphere_allow_unverified_ssl" {
  type    = bool
  default = true
}

variable "datacenter" { type = string }

variable "cluster" {
  type    = string
  default = null
}

variable "host" {
  type    = string
  default = null
}

variable "iso_datastore" {
  type        = string
  description = "Datastore containing the preseeded ISO (iso/)"
}

variable "vm_datastore" {
  type        = string
  default     = null
  description = "Datastore for VM runtime files and disks (defaults to var.iso_datastore)"
}

variable "network" { type = string }

variable "iso_name" {
  type        = string
  description = "Preseeded ISO filename inside the iso/ folder on iso_datastore"
}

variable "name_prefix" {
  type    = string
  default = "debian-ha"
}

variable "cpus" {
  type    = number
  default = 2
}

variable "memory_mb" {
  type    = number
  default = 2048
}

variable "disk_size_gb" {
  type    = number
  default = 20
}

variable "vip" { type = string }

variable "cidr_prefix" {
  type    = number
  default = 24
}

variable "vrrp_password" {
  type      = string
  default   = null
  sensitive = true
}

variable "vrrp_router_id" {
  type    = number
  default = 51
}

variable "nfs_server" { type = string }
variable "nfs_export" { type = string }

variable "nfs_subdir" {
  type    = string
  default = "apache-www"
}

variable "enable_anti_affinity" {
  type    = bool
  default = true
}

variable "linked_clone" {
  type        = bool
  default     = true
  description = "Clone nodes as linked clones from the template snapshot"
}

variable "vm_wait_timeout_minutes" {
  type        = number
  default     = 45
  description = "Timeout in minutes to wait for VM creation/cloning and guest IP"
}
