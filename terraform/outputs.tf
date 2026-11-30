output "vm_names" { value = vsphere_virtual_machine.node[*].name }
output "node_ips" { value = vsphere_virtual_machine.node[*].default_ip_address }
output "static_files_path" { value = vsphere_file.static_index.destination_file }
output "ansible_inventory" { value = local_file.ansible_inventory.filename }
output "ansible_ssh_key" { value = local_sensitive_file.ansible_key.filename }
