output "template_name" { value = vsphere_virtual_machine.template.name }
output "vm_names" { value = vsphere_virtual_machine.node[*].name }
output "node_ips" { value = vsphere_virtual_machine.node[*].default_ip_address }
output "ansible_inventory" { value = local_file.ansible_inventory.filename }
output "ansible_ssh_key" { value = "${path.module}/../ansible/id_ed25519" }
