{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

{
  packages = with pkgs; [
    typst
    git
    curl
    gawk
    xorriso
    cpio
    openssh
  ];

  languages.opentofu.enable = true;
  languages.ansible.enable = true;

  scripts.download-iso.exec = ''
    set -euo pipefail
    BASE_URL="https://cdimage.debian.org/debian-cd/current/amd64/iso-cd"
    ISO_FILE=$(curl -fsSL "$BASE_URL/SHA256SUMS" | awk '/debian-[0-9].*-amd64-netinst\.iso$/ {print $2; exit}')
    if [ -z "$ISO_FILE" ]; then
      echo "Failed to resolve Debian netinst ISO filename from $BASE_URL/SHA256SUMS" >&2
      exit 1
    fi
    OUT_FILE="''${1:-debian-netinst.iso}"
    echo "Downloading $BASE_URL/$ISO_FILE -> $OUT_FILE"
    curl -fL --progress-bar -o "$OUT_FILE" "$BASE_URL/$ISO_FILE"
  '';

  scripts.preseed-iso.exec = ''
    set -euo pipefail
    IN_ISO="''${1:-debian-netinst.iso}"
    OUT_ISO="''${2:-debian-netinst-preseed-cnx8.iso}"
    KEY_FILE="''${DEVENV_ROOT:-.}/ansible/id_ed25519"

    if [ ! -f "$IN_ISO" ]; then
      echo "Input ISO not found: $IN_ISO (run download-iso first)" >&2
      exit 1
    fi

    if [ ! -f "$KEY_FILE" ]; then
      mkdir -p "$(dirname "$KEY_FILE")"
      ssh-keygen -t ed25519 -N "" -f "$KEY_FILE"
    fi
    PUB_KEY=$(ssh-keygen -y -f "$KEY_FILE")

    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT

    ISO_FILES=$(xorriso -indev "$IN_ISO" -find / -type f 2>/dev/null)
    INITRD_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(install\.amd/)?initrd\.gz'?$" | tr -d "'" | head -n1)
    GTK_INITRD_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/install\.amd/gtk/initrd\.gz'?$" | tr -d "'" | head -n1 || true)
    ISOLINUX_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?isolinux\.cfg'?$" | tr -d "'" | head -n1)
    TXT_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?txt\.cfg'?$" | tr -d "'" | head -n1)
    GTK_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?gtk\.cfg'?$" | tr -d "'" | head -n1 || true)
    GRUB_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/boot/grub/grub\.cfg'?$" | tr -d "'" | head -n1)

    xorriso -osirrox on -indev "$IN_ISO" \
      -extract "$INITRD_ISO" "$TMP/initrd.gz" \
      -extract "$ISOLINUX_ISO" "$TMP/isolinux.cfg" \
      -extract "$TXT_ISO" "$TMP/txt.cfg" \
      -extract "$GRUB_ISO" "$TMP/grub.cfg"
    if [ -n "$GTK_INITRD_ISO" ]; then
      xorriso -osirrox on -indev "$IN_ISO" -extract "$GTK_INITRD_ISO" "$TMP/gtk-initrd.gz"
    fi
    if [ -n "$GTK_ISO" ]; then
      xorriso -osirrox on -indev "$IN_ISO" -extract "$GTK_ISO" "$TMP/gtk.cfg"
    fi
    chmod u+w "$TMP"/*

    # Configure dhcpcd to use the NIC MAC address (clientid) instead of duid so
    # vSphere clones receive unique DHCP IPs without needing cloud-init or a
    # separate clone-init script.
    cat > "$TMP/preseed.cfg" <<EOF
    d-i debian-installer/locale string en_US.UTF-8
    d-i keyboard-configuration/xkb-keymap select us
    d-i mirror/country string manual
    d-i mirror/http/hostname string deb.debian.org
    d-i mirror/http/directory string /debian
    d-i time/zone string UTC
    d-i partman-auto/method string regular
    d-i partman-partitioning/confirm_write_new_label boolean true
    d-i partman/choose_partition select finish
    d-i partman/confirm boolean true
    d-i partman/confirm_nooverwrite boolean true
    d-i passwd/root-login boolean false
    d-i passwd/username string debian
    d-i passwd/user-password-crypted password \$6\$cnx8virt\$CjbeWDKBCrjx7Ma8CTB/lS78eUGmHNpvmejr4/PKKzUnJrEc8hXt9SKJZ.AwcfDcz/yniewM3wqxHRwsrAy7I/
    tasksel tasksel/first multiselect
    d-i pkgsel/include string openssh-server open-vm-tools sudo python3 nfs-common apache2 keepalived curl
    d-i grub-installer/only_debian boolean true
    d-i grub-installer/bootdev string default
    d-i finish-install/reboot_in_progress note
    d-i preseed/late_command string \\
      in-target sh -c 'mkdir -p /home/debian/.ssh && chmod 700 /home/debian/.ssh && echo "$PUB_KEY" > /home/debian/.ssh/authorized_keys && chmod 600 /home/debian/.ssh/authorized_keys && chown -R debian:debian /home/debian/.ssh && echo "debian ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/debian && chmod 440 /etc/sudoers.d/debian && if [ -f /etc/dhcpcd.conf ]; then sed -i "s/^duid/#duid/; s/^#clientid/clientid/" /etc/dhcpcd.conf; fi && systemctl disable apache2 keepalived || true'
    EOF

    (cd "$TMP" && echo preseed.cfg | cpio -H newc -o -R 0:0 --quiet | gzip -c > "$TMP/overlay.gz")
    cat "$TMP/overlay.gz" >> "$TMP/initrd.gz"
    if [ -n "$GTK_INITRD_ISO" ]; then
      cat "$TMP/overlay.gz" >> "$TMP/gtk-initrd.gz"
    fi

    sed -i.bak 's/^timeout .*/timeout 10/' "$TMP/isolinux.cfg"
    grep -q '^ontimeout ' "$TMP/isolinux.cfg" || printf '\nontimeout install\n' >> "$TMP/isolinux.cfg"
    sed -i.bak '/auto=true/!s|---|auto=true priority=critical ---|' "$TMP/txt.cfg"
    if [ -n "$GTK_ISO" ]; then
      sed -i.bak '/^[[:space:]]*default /d; /^[[:space:]]*menu default/d; /auto=true/!s|---|auto=true priority=critical ---|' "$TMP/gtk.cfg"
    fi
    sed -i.bak '/auto=true/!s|---|auto=true priority=critical ---|' "$TMP/grub.cfg"
    {
      echo 'set default="Install"'
      echo "set timeout=1"
      grep -v -E '^set (default|timeout)=' "$TMP/grub.cfg"
    } > "$TMP/grub.cfg.new"
    mv "$TMP/grub.cfg.new" "$TMP/grub.cfg"

    rm -f "$OUT_ISO"
    set -- \
      -map "$TMP/initrd.gz" "$INITRD_ISO" \
      -map "$TMP/isolinux.cfg" "$ISOLINUX_ISO" \
      -map "$TMP/txt.cfg" "$TXT_ISO" \
      -map "$TMP/grub.cfg" "$GRUB_ISO"
    if [ -n "$GTK_INITRD_ISO" ]; then
      set -- "$@" -map "$TMP/gtk-initrd.gz" "$GTK_INITRD_ISO"
    fi
    if [ -n "$GTK_ISO" ]; then
      set -- "$@" -map "$TMP/gtk.cfg" "$GTK_ISO"
    fi
    xorriso -indev "$IN_ISO" -outdev "$OUT_ISO" -boot_image any replay "$@"

    echo "Created preseeded ISO: $OUT_ISO"
  '';
}
