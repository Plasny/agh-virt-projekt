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
    URL="https://deb.debian.org/debian/dists/stable/main/installer-amd64/current/images/netboot/mini.iso"
    OUT_FILE="''${1:-debian-mini.iso}"
    echo "Downloading $URL -> $OUT_FILE"
    curl -fL --progress-bar -o "$OUT_FILE" "$URL"
  '';

  scripts.preseed-iso.exec = ''
    set -euo pipefail
    IN_ISO="''${1:-debian-mini.iso}"
    OUT_ISO="''${2:-debian-mini-preseed-cnx8.iso}"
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
    ISOLINUX_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?isolinux\.cfg'?$" | tr -d "'" | head -n1)
    TXT_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/(isolinux/)?txt\.cfg'?$" | tr -d "'" | head -n1)
    GRUB_ISO=$(printf '%s\n' "$ISO_FILES" | grep -E "^'?/boot/grub/grub\.cfg'?$" | tr -d "'" | head -n1)

    xorriso -osirrox on -indev "$IN_ISO" \
      -extract "$INITRD_ISO" "$TMP/initrd.gz" \
      -extract "$ISOLINUX_ISO" "$TMP/isolinux.cfg" \
      -extract "$TXT_ISO" "$TMP/txt.cfg" \
      -extract "$GRUB_ISO" "$TMP/grub.cfg"
    chmod u+w "$TMP"/*

    MIRRORS="deb.debian.org ftp.pl.debian.org ftp.de.debian.org ftp.nl.debian.org ftp.fr.debian.org ftp.uk.debian.org ftp.us.debian.org"

    mkdir -p "$TMP/overlay/var/lib/dpkg/info" \
      "$TMP/overlay/usr/lib/debian-installer/retriever" \
      "$TMP/overlay/usr/lib/pre-pkgsel.d"

    (cd "$TMP/overlay" && gzip -dc "$TMP/initrd.gz" | cpio -idm \
      var/lib/dpkg/info/choose-mirror.postinst \
      usr/lib/debian-installer/retriever/net-retriever 2>/dev/null)
    chmod u+w "$TMP/overlay/var/lib/dpkg/info/choose-mirror.postinst" \
      "$TMP/overlay/usr/lib/debian-installer/retriever/net-retriever"

    cat > "$TMP/overlay/preseed.cfg" <<EOF
    d-i debian-installer/locale string en_US.UTF-8
    d-i keyboard-configuration/xkb-keymap select us
    d-i netcfg/choose_interface select auto
    d-i netcfg/get_hostname string debian
    d-i netcfg/get_domain string localdomain
    d-i mirror/country string manual
    d-i mirror/http/hostname string deb.debian.org
    d-i mirror/http/directory string /debian
    d-i mirror/http/proxy string
    d-i apt-setup/mirror/error select Ignore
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
    d-i preseed/late_command string \\
      in-target sh -c 'mkdir -p /home/debian/.ssh && chmod 700 /home/debian/.ssh && echo "$PUB_KEY" > /home/debian/.ssh/authorized_keys && chmod 600 /home/debian/.ssh/authorized_keys && chown -R debian:debian /home/debian/.ssh && echo "debian ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/debian && chmod 440 /etc/sudoers.d/debian'
    EOF

    awk -v mirrors="$MIRRORS" '
      /^choose-mirror$/ {
        print "db_get mirror/suite && SUITE=\"$RET\" || true"
        print "[ -n \"$SUITE\" ] || SUITE=\"stable\""
        print "db_get mirror/http/directory && DIR=\"$RET\" || true"
        print "[ -n \"$DIR\" ] || DIR=\"/debian\""
        print "db_get mirror/http/hostname && CUR_MIRROR=\"$RET\" || true"
        print "for m in $CUR_MIRROR " mirrors "; do"
        print "\t[ -n \"$m\" ] || continue"
        print "\tif wget -q --spider --timeout=5 --tries=2 \"http://''${m}''${DIR}/dists/''${SUITE}/Release\" 2>/dev/null && \\"
        print "\t   wget -q --spider --timeout=5 --tries=2 \"http://''${m}''${DIR}/dists/''${SUITE}/Release.gpg\" 2>/dev/null; then"
        print "\t\tdb_set mirror/http/hostname \"$m\""
        print "\t\tlogger -t choose-mirror \"selected reachable mirror: $m\""
        print "\t\tbreak"
        print "\tfi"
        print "\tlogger -t choose-mirror \"mirror check failed: $m\""
        print "done"
      }
      { print }
    ' "$TMP/overlay/var/lib/dpkg/info/choose-mirror.postinst" > "$TMP/choose-mirror.postinst.new"
    mv "$TMP/choose-mirror.postinst.new" "$TMP/overlay/var/lib/dpkg/info/choose-mirror.postinst"
    chmod 0755 "$TMP/overlay/var/lib/dpkg/info/choose-mirror.postinst"

    awk -v mirrors="$MIRRORS" '
      /fetch-url -c "\$\{protocol\}:\/\/\$\{hostname\}\$\{directory\}\/\$1" "\$2"/ {
        print "\t\t\tif fetch-url -c \"''${protocol}://''${hostname}''${directory}/$1\" \"$2\"; then"
        print "\t\t\t\treturn 0"
        print "\t\t\tfi"
        print "\t\t\tfor m in " mirrors "; do"
        print "\t\t\t\t[ \"$m\" = \"$hostname\" ] && continue"
        print "\t\t\t\tlog \"retrying $1 from fallback mirror: $m\""
        print "\t\t\t\tif fetch-url -c \"''${protocol}://''${m}''${directory}/$1\" \"$2\"; then"
        print "\t\t\t\t\thostname=\"$m\""
        print "\t\t\t\t\tdb_set \"mirror/''${protocol}/hostname\" \"$m\" || true"
        print "\t\t\t\t\treturn 0"
        print "\t\t\t\tfi"
        print "\t\t\tdone"
        print "\t\t\treturn 1"
        next
      }
      { print }
    ' "$TMP/overlay/usr/lib/debian-installer/retriever/net-retriever" > "$TMP/net-retriever.new"
    mv "$TMP/net-retriever.new" "$TMP/overlay/usr/lib/debian-installer/retriever/net-retriever"
    chmod 0755 "$TMP/overlay/usr/lib/debian-installer/retriever/net-retriever"

    cat > "$TMP/overlay/usr/lib/pre-pkgsel.d/10mirror-fallback" <<EOF
    #!/bin/sh
    set -eu

    FALLBACK_MIRRORS="$MIRRORS"

    mkdir -p /target/etc/apt/apt.conf.d
    cat > /target/etc/apt/apt.conf.d/99mirror-retries <<'APTEOF'
    Acquire::Retries "3";
    Acquire::http::Timeout "15";
    APTEOF

    SUITE=""
    COMPS="main non-free-firmware"
    if [ -f /target/etc/apt/sources.list ]; then
    	PRIMARY_LINE=\$(grep -E '^deb[[:space:]]+http://[^/]+/debian[[:space:]]+' /target/etc/apt/sources.list | head -n1 || true)
    	if [ -n "\$PRIMARY_LINE" ]; then
    		REST=\$(printf '%s\n' "\$PRIMARY_LINE" | sed -E 's|^deb[[:space:]]+http://[^/]+/debian[[:space:]]+||')
    		SUITE=\$(printf '%s\n' "\$REST" | awk '{print \$1}')
    		COMPS=\$(printf '%s\n' "\$REST" | cut -d' ' -f2-)
    	fi
    	cp /target/etc/apt/sources.list /target/etc/apt/sources.list.bak
    fi
    if [ -z "\$SUITE" ] && [ -f /target/etc/os-release ]; then
    	SUITE=\$(sed -n 's/^VERSION_CODENAME=//p' /target/etc/os-release | tr -d '"' | head -n1 || true)
    fi
    [ -n "\$SUITE" ] || SUITE="stable"

    ADDED=0
    for m in \$FALLBACK_MIRRORS; do
    	if wget -q --spider --timeout=5 --tries=1 "http://\''${m}/debian/dists/\''${SUITE}/Release" 2>/dev/null; then
    		LINE="deb http://\''${m}/debian \''${SUITE} \''${COMPS}"
    		if [ ! -f /target/etc/apt/sources.list ] || ! grep -Fq "\$LINE" /target/etc/apt/sources.list; then
    			printf '%s\n' "\$LINE" >> /target/etc/apt/sources.list
    		fi
    		ADDED=\$((ADDED + 1))
    		[ "\$ADDED" -ge 3 ] && break
    	fi
    done

    if ! in-target apt-get update >/dev/null 2>&1; then
    	if [ -f /target/etc/apt/sources.list.bak ]; then
    		mv /target/etc/apt/sources.list.bak /target/etc/apt/sources.list
    		in-target apt-get update >/dev/null 2>&1 || true
    	fi
    else
    	rm -f /target/etc/apt/sources.list.bak
    fi
    EOF
    chmod 0755 "$TMP/overlay/usr/lib/pre-pkgsel.d/10mirror-fallback"

    (cd "$TMP/overlay" && find . -type f | sed 's|^\./||' | cpio -H newc -o -R 0:0 --quiet | gzip -c >> "$TMP/initrd.gz")

    sed -i.bak 's/^timeout .*/timeout 10/' "$TMP/isolinux.cfg"
    grep -q '^ontimeout ' "$TMP/isolinux.cfg" || printf '\nontimeout install\n' >> "$TMP/isolinux.cfg"
    sed -i.bak '/auto=true/!s|---|auto=true priority=critical ---|' "$TMP/txt.cfg"
    sed -i.bak '/auto=true/!s|---|auto=true priority=critical ---|' "$TMP/grub.cfg"
    {
      echo "set default=0"
      echo "set timeout=1"
      grep -v -E '^set (default|timeout)=' "$TMP/grub.cfg"
    } > "$TMP/grub.cfg.new"
    mv "$TMP/grub.cfg.new" "$TMP/grub.cfg"

    rm -f "$OUT_ISO"
    xorriso -indev "$IN_ISO" -outdev "$OUT_ISO" -boot_image any replay \
      -map "$TMP/initrd.gz" "$INITRD_ISO" \
      -map "$TMP/isolinux.cfg" "$ISOLINUX_ISO" \
      -map "$TMP/txt.cfg" "$TXT_ISO" \
      -map "$TMP/grub.cfg" "$GRUB_ISO"

    echo "Created preseeded ISO: $OUT_ISO"
  '';
}
