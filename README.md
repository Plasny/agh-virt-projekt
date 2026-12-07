# vSphere Debian Apache HA (OpenTofu + Ansible)

Enter the `devenv` shell (`devenv shell` or `direnv allow`):

1. **Download official Debian `netinst` ISO and build the preseeded ISO**:
   ```bash
   download-iso
   preseed-iso
   ```
   This generates `ansible/id_ed25519` (if not already present) and builds `debian-netinst-preseed-cnx8.iso` (`xorriso`) with unattended boot, all required packages (`openssh-server`, `open-vm-tools`, `sudo`, `python3`, `nfs-common`, `apache2`, `keepalived`, `curl`), user `debian` (SSH key auth + local console password `debian`, passwordless `sudo`), and MAC-based DHCP (`clientid` in `/etc/dhcpcd.conf`) for clones.
2. **Upload `debian-netinst-preseed-cnx8.iso`** externally to the `D7` NFS share inside the `iso/` folder.
3. **Edit [terraform/terraform.tfvars](./terraform/terraform.tfvars)** with your vCenter, datastore (`iso_datastore`, `vm_datastore`), `iso_name`, VIP, and NFS details (optional: `linked_clone`, `vm_wait_timeout_minutes`, `vrrp_password`), then apply:
   ```bash
   tofu -chdir=terraform init
   tofu -chdir=terraform apply
   ```
   This provisions a template VM (`<name_prefix>-template`) from `iso/<iso_name>` on `iso_datastore` (`D7`) with all packages pre-installed, snapshots it, clones 2 Debian VMs (`linked_clone = true`) onto `vm_datastore`, and writes `ansible/inventory.ini`.
4. **Run Ansible** ([ansible/site.yaml](./ansible/site.yaml)) to mount only the `<nfs_subdir>` NFS subdirectory at `/mnt/nfs/<nfs_subdir>` (`nosuid,nodev,noexec`), upload [static/index.html](./static/index.html) (`0644`), and configure Keepalived (single VIP) and `apache2`:
   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/site.yaml
   ```
5. **Test the HA cluster** ([ansible/test.yaml](./ansible/test.yaml)) across baseline health, shared NFS, `apache2` stop/HTTP 403 health-check failover, `keepalived` stop/freeze failover, and VM reboot recovery:
   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/test.yaml
   ```
   (Skip the reboot test with `--skip-tags reboot`, or disable controller-side VIP checks with `-e test_vip_from_controller=false`.)
