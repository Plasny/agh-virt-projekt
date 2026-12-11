# Bezpieczeństwo zwirtualizowanych środowisk IT – raport z projektu

**Projekt 2 – treść:**

„Opracować system wirtualizacyjny HA wykorzystujący vSphere i maszyny wirtualne z systemem Linux, który ma zapewnić funkcjonowanie aplikacji usługi WWW (Apache web server). Każda z maszyn w klastrze ma realizować usługę serwera WWW, korzystając z dzielonego systemu dyskowego NFS. Serwer WWW ma być widoczny dla systemów zewnętrznych poprzez jeden adres IP”.

#### Użyte technologie

1. W celu stworzenia architektury w środowisku vSphere wykorzystaliśmy narzędzia [IaC](https://en.wikipedia.org/wiki/Infrastructure_as_code):
   - [OpenTofu](https://opentofu.org/) – narzędzie będące forkiem popularnego [Terraform](https://developer.hashicorp.com/terraform). Główną różnicą między nimi jest licencja. Pozwala opisać docelowy stan infrastruktury w deklaratywnym języku HCL. Terraform udostępnia [provider](https://registry.terraform.io/providers/hashicorp/vsphere/latest/docs) dla vSphere, który może być używany również przez [OpenTofu](https://search.opentofu.org/provider/hashicorp/vsphere/latest).
   - [Ansible](https://docs.ansible.com/) – narzędzie do automatyzacji procesów IT napisane w Pythonie. Pozwala łączyć się przez SSH z hosta, na którym zainstalowano Ansible (control node), z zarządzanymi maszynami (managed nodes) w celu ich zdalnej konfiguracji. Zbiór zadań Ansible nazywamy playbookiem, który jest zapisany w [YAML](https://en.wikipedia.org/wiki/YAML). Ansible wspiera również silnik szablonów [Jinja](https://jinja.palletsprojects.com/en/stable/).
   - Kod projektu zebraliśmy w repozytorium na platformie [GitHub](https://github.com/Plasny/agh-virt-projekt).
2. W celu zapewnienia HA wykorzystaliśmy protokół [VRRP](https://en.wikipedia.org/wiki/Virtual_Router_Redundancy_Protocol).
   - VRRP zapewnia wysoką dostępność z wykorzystaniem wirtualnego adresu IP (VIP). W przypadku awarii węzła MASTER węzeł BACKUP automatycznie przejmuje VIP, bez konieczności zmiany konfiguracji po stronie klientów.
   - Na serwerach uruchomiliśmy demona [Keepalived](https://www.keepalived.org/), będącego implementacją protokołu VRRP dla systemu Linux. Za jego konfigurację odpowiada Ansible.
3. Jako dystrybucję Linux wykorzystaliśmy Debian. Bazowym obrazem był [debian-13.8.0-amd64-netinst.iso](https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso).
4. Zgodnie z poleceniem wykorzystaliśmy popularny serwer HTTP [Apache](https://httpd.apache.org/). Jego konfigurację wykonaliśmy za pomocą Ansible.
5. Wykorzystaliśmy również dysk sieciowy NFS jako wspólną przestrzeń na pliki dla obu serwerów. Do montowania udziału NFS w Debianie użyliśmy pakietu `nfs-common`.
6. W celu uproszczenia zarządzania pakietami i zmiennymi wykorzystaliśmy [devenv](https://devenv.sh/). Jest to narzędzie oparte na menedżerze pakietów [Nix](https://en.wikipedia.org/wiki/Nix_(package_manager)), pozwalające tworzyć powtarzalne i izolowane środowiska programistyczne na podstawie plików konfiguracyjnych.
7. Kroki potrzebne do odtworzenia projektu znajdują się w pliku README.md we wspomnianym [repozytorium](https://github.com/Plasny/agh-virt-projekt).

#### Architektura

Poniższy diagram przedstawia architekturę naszego systemu:

![obrazek z architekturą](./arch.png)

- Klienci łączą się z systemem przez jeden wirtualny adres IP.
- Obie maszyny wirtualne działają na tym samym hoście ESXi.
- Do zarządzania środowiskiem wykorzystujemy vSphere.
- Udział NFS zawiera pliki serwowane przez Apache2 tj. `index.html`.

#### Techniczne szczegóły

- W `devenv.nix` zdefiniowaliśmy dwa skrypty Bash: `download-iso`, służący do pobrania obrazu ISO, oraz `preseed-iso`, przygotowujący obraz do automatycznej instalacji.
- `preseed-iso` modyfikuje ISO, dodając automatyczną instalację systemu. Definiuje m.in. układ partycji, użytkownika i dostęp przez SSH.
- Terraform odpowiada za utworzenie dwóch maszyn wirtualnych w vSphere i podłączenie do nich przygotowanego obrazu ISO. Dodatkowo lokalnie generuje plik `inventory.ini` wykorzystywany przez Ansible. Domyślne parametry VM:
  - `cpus = 2`
  - `memory_mb = 2048`
  - `disk_size_gb = 20`
  - `scsi_type = "pvscsi"`
  - `firmware = "bios"`
  - `guest_id = "debian11_64Guest"`
  - `network_interface.adapter_type = "vmxnet3"`
  - `cdrom = "iso/${var.iso_name}"`
- Na serwerach udział NFS jest montowany pod ścieżką `/mnt/nfs`, a wykorzystywany katalog to `apache-www`.
- Adresy IP maszyn są konfigurowane statycznie do, ponieważ Keepalived wymaga podania lokalnego adresu IP oraz adresu peera. Po restarcie adres przydzielony przez DHCP mógłby się zmienić, przez co konfiguracja Keepalived przestałaby odpowiadać rzeczywistym adresom. VIP również jest statyczny, ponieważ użytkownicy zewnętrzni powinni korzystać z jednego, niezmiennego adresu.
- Należy ustawić parametr jądra `net.ipv4.ip_nonlocal_bind`, aby Apache mógł nasłuchiwać na VIP również na maszynie, która aktualnie go nie posiada.
- Montowanie NFS zostało dodane do `/etc/fstab` z następującymi opcjami: `nfsvers=3,_netdev,nofail,x-systemd.mount-timeout=30s,x-systemd.requires=network-online.target,x-systemd.after=network-online.target`.
- Podczas uruchamiania systemu może się zdarzyć, że próba zamontowania udziału nastąpi przed nawiązaniem połączenia z serwerem NFS. Aby tego uniknąć, wykorzystaliśmy `network-online.target` oraz usługę `ifupdown-wait-online`:
  - `x-systemd.requires=network-online.target` – wymusza zależność od `network-online.target`.
  - `x-systemd.after=network-online.target` – określa kolejność uruchamiania. Montowanie nastąpi po osiągnięciu `network-online.target`.
  - `network-online.target` – target systemd oznaczający, że system uznaje konfigurację sieci za zakończoną.
  - `ifupdown-wait-online` – usługa systemd oczekująca na dostępność sieci. Po zakończeniu oczekiwania pozwala osiągnąć `network-online.target`.
  - `ifupdown-wait-online` został skonfigurowany, aby wstrzymywać osiągnięcie `network-online.target` do momentu uzyskania odpowiedzi ping z serwera NFS. Usługa może opóźnić target o maksymalnie 120 sekund.
- Wykorzystaliśmy moduł Headers Apache, aby dodać niestandardowy nagłówek HTTP `X-Served-By`. Pozwala określić, czy odpowiedź została zwrócona przez serwer 01, czy 02.
- W Keepalived ustawiliśmy różne priorytety dla węzłów MASTER i BACKUP: odpowiednio 101 i 100. Dodatkowo wykorzystujemy `vrrp_script` o nazwie `chk_apache`. Skrypt sprawdza za pomocą `curl`, czy lokalny Apache zwraca poprawną odpowiedź HTTP. W przypadku błędu obniża priorytet węzła o 20.
- W Ansible przygotowaliśmy również testy sprawdzające poprawność konfiguracji oraz zachowanie systemu podczas failover.

**Lista testów:**

- Baseline – sprawdza poprawność konfiguracji NFS, Apache, Keepalived i przypisania VIP do MASTER.
- NFS – sprawdza współdzielenie plików między MASTER i BACKUP przez NFS.
- Apache Stop – zatrzymuje Apache na MASTER i sprawdza przejęcie VIP przez BACKUP oraz powrót VIP po ponownym uruchomieniu Apache.
- Apache Unhealthy – wymusza błąd HTTP 403 na MASTER i sprawdza failover oraz failback po przywróceniu odpowiedzi HTTP 200.
- Keepalived Stop – zatrzymuje Keepalived na MASTER i sprawdza przejęcie VIP przez BACKUP oraz jego powrót.
- Reboot – restartuje MASTER i sprawdza przejęcie VIP przez BACKUP, przywrócenie montowania NFS oraz odzyskanie VIP przez MASTER.
- VIP Ownership – sprawdza, czy VIP znajduje się na oczekiwanym węźle.
- Split-Brain Prevention – sprawdza, czy VIP nie jest jednocześnie przypisany do obu węzłów.
- HTTP via VIP – sprawdza dostępność Apache i poprawną odpowiedź HTTP 200 przez VIP, z drugiego węzła.
- HTTP via Controller – sprawdza dostępność Apache przez VIP bezpośrednio z kontrolera Ansible.
