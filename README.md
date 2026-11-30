# vSphere Debian Apache HA (OpenTofu + Ansible)

Enter the `devenv` shell (`devenv shell` or `direnv allow`):

1. **Download official Debian `mini.iso`**:
   ```bash
   download-iso
   ```
2. **Edit [terraform/terraform.tfvars](./terraform/terraform.tfvars)** with your vCenter, VIP, and NFS details, then apply:
   ```bash
   tofu -chdir=terraform init
   tofu -chdir=terraform apply
   ```
   This generates `ansible/id_ed25519`, builds `debian-preseed.iso` (`xorriso`), uploads it to `D7`, provisions 2 Debian VMs (`debian11_64Guest`), creates `apache-www/index.html` on `D7`, and writes `ansible/inventory.ini`.
3. **Run Ansible** ([ansible/site.yaml](./ansible/site.yaml)) to configure NFS (`/mnt/nfs`), Keepalived (single VIP), and `apache2`:
   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/site.yaml
   ```
