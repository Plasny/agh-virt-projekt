# vSphere Debian Apache HA with OpenTofu and Ansible

##### Steps to reproduce

1. Download official Debian mini ISO and build the preseeded ISO. Use devenv scripts `download-iso` and `preseed-iso`. This generates SSH keys used by Ansible `ansible/id_ed25519` and creates `debian-mini-preseed-cnx8.iso`


2. Upload `debian-mini-preseed-cnx8.iso` to VMware datastore inside the `iso/` folder.


3. Edit `./terraform/terraform.tfvars` to supply OpenTofu with values for variables.
    Required variables:
    - `datacenter`
    - `iso_datastore`
    - `vm_datastore`
    - `network`
    - `iso_name`
    - `vip`
    - `nfs_server`
    - `nfs_export`
    - `vsphere_user`
    - `vsphere_password`
    - `vsphere_server`


4. Use open OpenTofu to create the infrastructure using vSphere:

   ```bash
   tofu -chdir=terraform init
   tofu -chdir=terraform apply
   ```
   This provisions 2 Debian VMs booting from `iso/<iso_name>` on `iso_datastore` with VM disks on `vm_datastore`. It also creates `ansible/inventory.ini` local file.


5. Run Ansible `./ansible/site.yaml` 
    - to mount NFS `/mnt/nfs`
    - upload `./static/index.html` into `/mnt/nfs/<nfs_subdir>`
    - configure `Keepalived` and `apache2`:

   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/site.yaml
   ```


6. Optionally Test the HA setup using `./ansible/test.yaml`. It provides a baseline healthcheck for NFS and `apache2`. It also performs failover tests to verify if `Keepalived` provides HA.

   ```bash
   ansible-playbook -i ansible/inventory.ini ansible/test.yaml
   ```
