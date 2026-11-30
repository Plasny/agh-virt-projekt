{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

{
  packages = with pkgs; [
    git
    curl
    gawk
    xorriso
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
}
