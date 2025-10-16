# SERWER / FOKS

Obraz i instalacja:

https://ubuntu.com/download/server

Po konfiguracji system ma umożliwiać:

- zdalne logowanie przez SSH (na hasła),
- pracę kilku użytkowników z różnymi poziomami dostępu,
- prosty podział ról (administracja, deweloperzy, użytkownicy Dockera),
- uporządkowaną strukturę katalogów `/srv/apps` i `/srv/data`.
- wykorzystanie GPU NVIDIA w kontenerach (CUDA / AI).

### Struktura użytkowników i grup:

| Użytkownik | Grupy | Opis |
| --- | --- | --- |
| **kuba** | sudo, docker, docker-users, dev-admins, foks | Administrator techniczny, członek koła FOKS |
| **admin** | sudo, docker, docker-users, dev-admins, foks | Konto ogólne administracji |
| **wojciech** | sudo, docker, docker-users, dev-admins, foks | Wykładowca i opiekun koła FOKS |
| **emil** | sudo, docker, docker-users, dev-admins, foks | Wykładowca i opiekun koła FOKS |
| **FOKS** | docker, docker-users, foks | Konto zespołowe dla koła FOKS |
| /*indywidualne konta FOKS*/ | docker, docker-users, foks | Konta indywidualne dla członków koła FOKS. Utworzone później |
| /*studenci*/ | docker-users | Konta indywidualne dla studentów. Utworzone później |

<aside>
❗

Hasło wymagane przy logowaniu przez SSH.

Przy pierwszym logowaniu wymuszana jest zmiana hasła.

</aside>

### Struktura katalogów razem z przykładowymi katalogami dla kontenerów docker:

```r
/srv/
 ├── apps/           # pliki Docker Compose, aplikacje
 │   ├── traefik/    # wewnątrz pliki docker-compose.yml
 │   ├── rag/
 │   ├── ollama/
 │   └── qdrant/
 └── data/           # dane i wolumeny wykorzystywane przez docker-compose.yml
     ├── openwebui/
     ├── ollama/
     ├── qdrant/
     └── rag_docs/

```

### Komponenty do instalacji

| Pakiet | Funkcja |
| --- | --- |
| **openssh-server** | zdalny dostęp (SSH) |
| **docker-ce**, **docker-compose-plugin** | uruchamianie kontenerów |
| **btop**, **jq**, **net-tools**, **git**, **curl**, **wget**, **fail2ban**, **tcpdump** | narzędzia pomocnicze |
| **nvidia-driver**, **nvidia-container-toolkit** | obsługa GPU NVIDIA dla projektów AI |

# Instalacja i konfiguracja

Skrypt instalacyjny SSH:

```bash
apt install -y openssh-server
systemctl enable --now ssh
# podmień LUB dopisz ustawienia
if grep -qE '^\s*PasswordAuthentication\s' /etc/ssh/sshd_config; then
  sed -i 's/^\s*PasswordAuthentication\s.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
else
  echo 'PasswordAuthentication yes' >> /etc/ssh/sshd_config
fi
if grep -qE '^\s*PermitRootLogin\s' /etc/ssh/sshd_config; then
  sed -i 's/^\s*PermitRootLogin\s.*/PermitRootLogin no/' /etc/ssh/sshd_config
else
  echo 'PermitRootLogin no' >> /etc/ssh/sshd_config
fi
systemctl restart ssh
```

Skrypt instalacyjny narzędzi:

```bash
apt install -y ca-certificates curl gnupg lsb-release htop jq git net-tools wget fail2ban tcpdump btop openssl acl pciutils
mkdir -p /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt update
apt install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable --now docker
```

Instalowanie sterowników i toolkita GPU NVIDIA (pomiń, jeśli brak GPU):

```bash
if lspci | grep -i nvidia >/dev/null 2>&1; then
  echo "Wykryto GPU NVIDIA — instaluję"
  apt install -y ubuntu-drivers-common
  ubuntu-drivers autoinstall 
  distribution=$(. /etc/os-release; echo $ID$VERSION_ID)
  curl -s -L https://nvidia.github.io/libnvidia-container/gpgkey \
    | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -s -L https://nvidia.github.io/libnvidia-container/${distribution}/libnvidia-container.list \
    | tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
  apt update
  apt install -y nvidia-container-toolkit
  nvidia-ctk runtime configure --runtime=docker
  systemctl restart docker
  echo "GPU NVIDIA skonfigurowane. Zrób reboot."
else
  echo "Brak GPU NVIDIA — pomijam instalację sterowników/toolkita."
fi
```

Tworzenie grup:

```bash
groupadd -f docker-users
groupadd -f dev-admins
groupadd -f foks
```

Tworzenie użytkowników i dopisywanie ich do grup:

```bash
FORCE_RESET_EXISTING=false   # true resetowanie hasła istniejącym kontom

declare -A USERS=(
  [kuba]="sudo,docker,dev-admins,docker-users,foks"
  [admin]="sudo,docker,dev-admins,docker-users,foks"
  [wojciech]="sudo,docker,dev-admins,docker-users,foks"
  [emil]="sudo,docker,dev-admins,docker-users,foks"
  [FOKS]="docker,docker-users,foks"
)

gen_pass() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 12
  else
    tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16; echo
  fi
}

PASSFILE="/srv/backup/user_passwords_$(date +%F).txt"
mkdir -p /srv/backup
: > "$PASSFILE"
chmod 600 "$PASSFILE"

for user in "${!USERS[@]}"; do
  if id -u "$user" >/dev/null 2>&1; then
    usermod -aG "${USERS[$user]}" "$user"
    if [ "$FORCE_RESET_EXISTING" = true ]; then
      PASS="$(gen_pass)"
      echo "$user:$PASS" | chpasswd
      passwd --expire "$user"
      echo "$user : $PASS" >> "$PASSFILE"
      echo "ZAKTUALIZOWANO grupy i ZRESETOWANO hasło: $user"
    else
      echo "ZAKTUALIZOWANO grupy (bez zmiany hasła): $user"
    fi
  else
    useradd -m -s /bin/bash -G "${USERS[$user]}" "$user"
    PASS="$(gen_pass)"
    echo "$user:$PASS" | chpasswd
    passwd --expire "$user"
    echo "$user : $PASS" >> "$PASSFILE"
    echo "UTWORZONO konto i ustawiono hasło tymczasowe: $user"
  fi
done
echo "Hasła (tylko dla nowo utworzonych / wymuszonych) zapisano w: $PASSFILE (600)"

```

Tworzenie katalogów:

```bash
mkdir -p /srv/apps/{traefik,rag,ollama,qdrant}
mkdir -p /srv/data/{openwebui,ollama,qdrant,rag_docs}
mkdir -p /srv/backup
chown -R root:docker /srv
# dodawanie uprawnień dla grupy docker
# nowe pliki/katalogi odziedziczą grupę 'docker'
find /srv -type d -exec chmod 2775 {} \;
# dla plików (jeśli już jakieś istnieją) — dodaj zapis dla grupy
find /srv -type f -exec chmod 664 {} \;
```

Stała sieć “labnet” do komunikacji między usługami:

```bash
docker network create labnet
```

<aside>
❗

sieć labnet ma być używana w każdym pliku konfiguracyjnym `docker-compose.yml` 

</aside>

## BACKUP KONFIGURACJI:

Backup i odtwarzanie konfiguracji:

```bash
mkdir -p /srv/backup

# Kopia krytycznych plików użytkowników i grup
cp /etc/passwd /etc/group /etc/shadow /etc/gshadow /srv/backup/

# Backup projektu /srv (z datą)
tar -czf /srv/backup/srv_backup_$(date +%F).tar.gz /srv
```

Odtwarzanie:

```bash
sudo cp /srv/backup/passwd /etc/
sudo cp /srv/backup/group /etc/
sudo cp /srv/backup/shadow /etc/
sudo cp /srv/backup/gshadow /etc/
```

Backup katalogów projektowych:

```bash
sudo tar -czf /srv/backup/srv_backup_$(date +%F).tar.gz /srv
```

! CRON do automatycznego backupu co noc:

```bash
sudo crontab -e
0 3 * * * /usr/bin/tar -czf /srv/backup/srv_backup_$(date +\%F).tar.gz /srv >/dev/null 2>&1
```