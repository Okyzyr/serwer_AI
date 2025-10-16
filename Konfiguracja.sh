#!/bin/bash
set -e  # zakończ jeśli błąd

### 0) Aktualizacja systemu
apt update && apt -y upgrade

### 1) SSH – logowanie hasłem + blokada roota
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

### 2) Narzędzia + Docker CE + Compose
apt install -y ca-certificates curl gnupg lsb-release htop jq git net-tools wget fail2ban tcpdump btop openssl acl pciutils
mkdir -p /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" > /etc/apt/sources.list.d/docker.list
apt update
apt install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
systemctl enable --now docker

### 3) GPU NVIDIA – sterownik + toolkit (pomiń, jeśli brak GPU)
if lspci | grep -i nvidia >/dev/null 2>&1; then
  echo "Wykryto GPU NVIDIA — instaluję sterowniki i toolkit..."
  apt install -y ubuntu-drivers-common
  ubuntu-drivers autoinstall   # po tym zwykle warto zrobić reboot
  distribution=$(. /etc/os-release; echo $ID$VERSION_ID)
  curl -s -L https://nvidia.github.io/libnvidia-container/gpgkey \
    | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
  curl -s -L https://nvidia.github.io/libnvidia-container/${distribution}/libnvidia-container.list \
    | tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
  apt update
  apt install -y nvidia-container-toolkit
  nvidia-ctk runtime configure --runtime=docker
  systemctl restart docker
  echo "GPU NVIDIA skonfigurowane. Po zakończeniu instalacji zrób reboot."
else
  echo "Brak GPU NVIDIA — pomijam instalację sterowników/toolkita."
fi

### 4) Dodawanie grup
groupadd -f docker-users
groupadd -f dev-admins
groupadd -f foks

### 5) Użytkownicy + przypisanie do grup + (opcjonalne) reset haseł istniejących
FORCE_RESET_EXISTING=false   # ustaw true, jeśli chcesz zresetować hasła istniejącym kontom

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

### 6) Struktura katalogów + uprawnienia (root:docker, setgid)
mkdir -p /srv/apps/{traefik,rag,ollama,qdrant}
mkdir -p /srv/data/{openwebui,ollama,qdrant,rag_docs}
mkdir -p /srv/backup

chown -R root:docker /srv
# setgid na katalogach → nowe pliki dziedziczą grupę 'docker'
find /srv -type d -exec chmod 2775 {} \;
# pliki → RW dla grupy
find /srv -type f -exec chmod 664 {} \;

# (opcjonalnie) ACL dla docker-users, jeśli nie dodajesz ich do 'docker'
# setfacl -R -m g:docker-users:rwx /srv
# setfacl -R -d -m g:docker-users:rwx /srv

### 7) Stała sieć Docker do projektów
docker network create labnet || true


### 8) Backup konfiguracji systemu i użytkowników
mkdir -p /srv/backup

# Kopia krytycznych plików użytkowników i grup
cp /etc/passwd /etc/group /etc/shadow /etc/gshadow /srv/backup/

# Backup projektu /srv (z datą)
# tar -czf /srv/backup/srv_backup_$(date +%F).tar.gz /srv

echo "Backup konfiguracji i danych zapisany w /srv/backup/"


echo "=== KONIEC. Zrób reboot (szczególnie jeśli instalowałeś sterownik NVIDIA). ==="
