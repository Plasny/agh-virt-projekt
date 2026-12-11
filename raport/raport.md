## Bezpieczeństwo zwirtualizowanych środowisk IT - Raport z Projektu

Projekt 2 - Treść:
"Opracować system wirtualizacyjny HA wykorzystujący  vSphere i maszyny wirtualne z systemem Linux, który ma zapewnić funkcjonowanie aplikacji usługi WWW (Apache web server). Każda z maszyn w klastrze ma realizować usługę serwera usługi WWW korzystając z dzielonego systemu dyskowego NFS. Serwer WWW ma być widoczny przez systemy zewnętrzne poprzez jeden adres IP"

##### Użyte technologie

1. W celu stworzenia architektury w środowisku vSphere użyliśmy narzędzi [IaC](https://en.wikipedia.org/wiki/Infrastructure_as_code):
    - [OpenTofu](https://opentofu.org/) - Narzędzie stworzone jako fork popularnego [Terraform]. Głowną różnicą miedzy nimi jest licencja. Pozwala opisać pożądany stan architektury w języku deklaratywnym HCL. Terraform zapewnia [provider](https://registry.terraform.io/providers/hashicorp/vsphere/latest/docs) dla vSphere który może być użyty również przez [OpenTofu](https://search.opentofu.org/provider/hashicorp/vsphere/latest)
    - [Ansible](https://docs.ansible.com/) - Narzędzie do automaratyzacji procesów IT napisane w Python. Pozwala łączyć się do do hostów, (nazywanych managed nodes) z hosta na którym zainstalowany ansible (nazywanego control node) przez SSH w celu zdalnej konfiguracji. Zbiór zadań Ansible nazywamy playbookiem, jest on napisany w [YAML](https://en.wikipedia.org/wiki/YAML). Dodatkowo Ansible wspiera silnik [Jinja](https://jinja.palletsprojects.com/en/stable/) w celu tworzenia szablonów
    - Kod zebraliśmy w repozytorium na platformie [GitHub](https://github.com/Plasny/agh-virt-projekt)
2. W celu zapewnienia HA użyliśmy protokołu [VRRP](https://en.wikipedia.org/wiki/Virtual_Router_Redundancy_Protocol).
    - VRRP to protokół zapewniający high availability z wykorzystaniem  wirtualnych adresów IP VIP. Jeżeli węzeł MASTER przestanie odpowiadać, BACKUP automatycznie przejmuje VIP bez konieczności zmiany konfiguracji.
    - Na Serverach uruchomiliśmy deamona [Keepalived](https://www.keepalived.org/), bedący implemetnacją protokołu VRRP pod Linuxem. Za jego konfigurację odpowidzialny był Ansible
3. Jako dystrybucję Linux wykorzystaliśmy Debian. Dokładny użyty obraz ISO to [debian-13.8.0-amd64-netinst.iso](https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso)
4. Zgodnie z poleceniem wykorzystane serwer http to bardzo popularne [Apache](https://httpd.apache.org/). Jego konfiguracja została wykonana z użyciem Ansible.
5. Zgodnie z poleceniem wykorzystaliśmy dysk sieciowy NFS jak wspólny storage dla obu serwerów. Share NFS został utworzony z użyciem dostępnego pod Debianem pakietu `nfs-common`.
6. W celu uproszenia zarządzania pakietami i zmiennymi użyliśmy [devenv](https://devenv.sh/). To narzędzie oparte na menedżerze pakietów Nix, które pozwala tworzyć powtarzalne i izolowane środowiska programistyczne na podstawie plików konfiguracyjnych.
7. Kroki potrzebne do odtworzenia znajdują się w README.md wspomnianego [repozytorium](https://github.com/Plasny/agh-virt-projekt)


##### Architektura

Poniższy diagram przedstawia architekutrę naszego sytemu:

![obrazek z architekturą](./arch.png)


- Klienci lączą się z system przez 1 virtualllne IP
- Obie VMki są postawione na tym samy hoście EXSi
- Do zarządnia wykorzystywany jest vSphere
- NFS mount zawiera pliki serwera Apache2 np. index.html w
#### Techniczne szczegóły:

- W devenv zdefiniwoany zostały 2 skrypty bash  służące do pobrania `download-iso` oraz preseed iso ISO `preseed-iso`.  Ich treść można obejrzeć w `devenv.nix`. 
-  preseed-iso modyfikuje ISO, dodając automatyczną instalację systemu. Definiuje gotowe partycjonowanie, użytkownika i dostępem przez SSH.
- Terraform jest odpowiedzlany za stworzenie dwóch VM z użyciem vSphere na których zostanie zainstalwoany preseeded ISO. Dodatkowo generuje on lokalnie plik inventory.ini do wykorzystania przez Ansible. domyślne paramtery VMek:
	- "cpus" = 2
    - "memory_mb" = 2048
    - "disk_size_gb" = 20
    - scsi_type = "pvscsi"
    - firmware = "bios"
    - guest_id = "debian11_64Guest"
    - network_interface.adapter_type = "vmxnet3"
    - cdrom: "iso/var.iso_name"
  
- Na Serwarach Mount NFS jest zamontowant pod `/mnt/nfs` a folder używany na share to `apache-www`
- IP serwerów są wybrane są ustawione statycznie, ponieważ VRRP wymaga aby podać w pliku konfiguracjnym IP własne oraz IP peera. Po rebootcie IP przydzielone przez DHCP może róznić się od IP które zostało skonfigurowane w Keepalived, co wymagało by zmiany konfiguracji i tym samym mogło hinderować HA. VIP również jest statyczne, to jednak wynika z tego że ewnętrzni użytkownicy powinni używać jednego IP.
- Należy ustawić parameter jądra `net.ipv4.ip_nonlocal_bind`, aby pozwolić na przypisanie VIP do interfejsu
- Mount NFS został dodany do `/etc/fstab` z następującymi opcjami: `nfsvers=3,_netdev,nofail,x-systemd.mount-timeout=30s,x-systemd.requires=network-online.target,x-systemd.after=network-online.target`
- Przy bootcie może zdarzyć się, że system spróbuje zmountować share zanim możliwe będzie połączenie z serwerem NFS. W takiej sytuacji share nie zostanie zamontowany. Aby tego uniknąc dodaliśmy do share opcje `x-systemd.requires=network-online.target,x-systemd.after=network-online.target` i użyliśmy usługi `ifupdown-wait-online`
    - `x-systemd.requires=network-online.target` - wymusza zależność od `network-online.target`
    - `x-systemd.after=network-online.target` – określa kolejność uruchamiania. Montowanie nastąpi dopiero po uruchomieniu `network-online.target`
    - `network-online.target` -  to target systemd oznaczający, że system uznaje konfigurację sieci za zakończoną i sieć jest gotowa do użycia
    - `ifupdown-wait-online` - usługa systemd, która czeka na zakończenie konfiguracji interfejsów zarządzanych przez ifupdown. Po zakończeniu oczekiwania pozwala osiągnąć `network-online.target`
    - w konfiguracji `ifupdown-wait-online` wybraliśmy, że czeka (maksymlanie 120 sekud) sprawdzając z użyciem Ping czy dostępność serwera NFS.
- Wykorzystaliśmy Moduł Headers Apache aby dodać niestandardowy nagłówek HTTP `X-Served-By`, który pozwala stwierdzić czy odpowiedź została zwrócna przez serwer 01 czy 02
- W keepalived wykrzystane jest inne prioty dla backup i mastera, obecnie 101 dla master i 100 dla backup. można dopasować. dodatkowo wykorzystujemy vrrp_script o naziwe `chk_apache`. skrypt sprawdza z użyciem `curl` czy lokalny proces Apache nie odpoiwada errorem 4xx lub 5xx na zpaytania i gdy tak jest to obniża priority o 20
- Dodatkowo w Ansible przygotowaliśmy testy które sprawdzają poprawność konfiguracji oraz co dzieje się w przypadku failover.
- Lista testów:
    - Baseline – sprawdza poprawność konfiguracji NFS, Apache, Keepalived i przypisania VIP do MASTER.
    - NFS – sprawdza współdzielenia plików między MASTER i BACKUP przez NFS.
    - Apache Stop – zatrzymanie Apache na MASTER i sprawdzenie przejęcia VIP przez BACKUP oraz powrotu VIP po ponownym uruchomieniu Apache.
    - Apache Unhealthy – wymuszenie błędu HTTP 403 na MASTER i sprawdzenie failover oraz failback po przywróceniu HTTP 200.
    - Keepalived Stop – zatrzymanie Keepalived na MASTER i sprawdzenie przejęcia VIP przez BACKUP oraz jego powrotu.
    - Reboot – restart MASTER, sprawdzenie przejęcia VIP przez BACKUP, przywrócenia NFS i odzyskania VIP przez MASTER.
    - VIP Ownership – sprawdzenie, czy VIP znajduje się na oczekiwanym węźle.
    - Split-Brain Prevention – sprawdzenie, czy VIP nie jest jednocześnie przypisany do obu węzłów.
    - HTTP via VIP – sprawdzenie dostępności Apache i poprawnej odpowiedzi HTTP 200 przez VIP z drugiego węzła.
    - HTTP via Controller – sprawdzenie dostępności Apache przez VIP bezpośrednio z kontrolera Ansible.
