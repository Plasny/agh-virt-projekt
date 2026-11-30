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

variable "datastore" { type = string }

variable "network" { type = string }

variable "iso_path" {
  type    = string
  default = "../debian-mini.iso"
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
