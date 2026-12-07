# vSphere Debian Apache HA (OpenTofu + Ansible)

Enter the `devenv` shell (`devenv shell` or `direnv allow`):

1. **Download official Debian `mini.iso` and build the preseeded ISO**:
   ```bash
   download-iso
   preseed-iso
   ```
   This generates `ansible/id_ed25519` (if not already present) and builds `debian-mini-preseed-cnx8.iso` (`xorriso`).
2. **Upload `debian-mini-preseed-cnx8.iso`** externally to the `D7` NFS share inside the `iso/` folder.
3. **Edit [terraform/terraform.tfvars](./terraform/terraform.tfvars)** with your vCenter, `iso_name`, VIP, and NFS details, then apply:
   ```bash
   tofu -chdir=terraform init
   tofu -chdir=terraform apply
   ```
   This provisions 2 Debian VMs (`debian11_64Guest`) booting from `iso/<iso_name>` on `iso_datastore` (`D7`) with VM disks on `vm_datastore`, and writes `ansible/inventory.ini`.
4. **Run Ansible** ([ansible/site.yaml](./ansible/site.yaml)) to mount NFS (`/mnt/nfs`), upload [static/index.html](./static/index.html) into `/mnt/nfs/<nfs_subdir>`, and configure Keepalived (single VIP) and `apache2`:
   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/site.yaml
   ```
5. **Test the HA cluster** ([ansible/test.yaml](./ansible/test.yaml)) across baseline health, shared NFS, `apache2` stop/HTTP 403 health-check failover, `keepalived` stop/freeze failover, and VM reboot recovery:
   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/test.yaml
   ```
   (Skip the reboot test with `--skip-tags reboot`, or disable controller-side VIP checks with `-e test_vip_from_controller=false`.)
