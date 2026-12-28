# Variables et fonctions communes aux scripts lancés sur le PC hôte.
set -euo pipefail
RACINE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESULTATS="$RACINE/resultats"
SECRETS="$RACINE/secrets.env"
CLE_SSH="$HOME/.ssh/sts_ed25519"

VM_NAS=sts-nas
VM_SAUV=sts-sauv
IP_NAS=192.168.56.10
IP_SAUV=192.168.56.20
RAM_MO="${RAM_MO:-1024}"
DOSSIER_VM="$HOME/VirtualBox VMs"
IMAGE_URL=https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
IMAGE_LOCALE="${IMAGE_LOCALE:-$HOME/sts/noble-server-cloudimg-amd64.img}"

mkdir -p "$RESULTATS"

titre()  { printf '\n\033[1;34m== %s ==\033[0m\n' "$*"; }
ok()     { printf '\033[32m[OK]\033[0m %s\n' "$*"; }
erreur() { printf '\033[31m[ERREUR]\033[0m %s\n' "$*" >&2; exit 1; }

OPTIONS_SSH=(-i "$CLE_SSH" -o StrictHostKeyChecking=accept-new
             -o UserKnownHostsFile="$HOME/.ssh/sts_known_hosts" -o ConnectTimeout=10 -o ServerAliveInterval=10
             -o ServerAliveCountMax=6 -o LogLevel=ERROR)
nas()  { ssh "${OPTIONS_SSH[@]}" "stsadmin@$IP_NAS" "$@"; }
sauv() { ssh "${OPTIONS_SSH[@]}" "stsadmin@$IP_SAUV" "$@"; }

charger_secrets() { [ -f "$SECRETS" ] || erreur "secrets.env absent : lancez d'abord ./02-deployer.sh"; . "$SECRETS"; }

# smb <utilisateur> <partage> <commandes smbclient>
smb() {
  local mdp="MDP_${1//./_}"
  smbclient "//$IP_NAS/$2" -m SMB3 --client-protection=encrypt -U "$1%${!mdp}" -c "$3"
}
horodatage() { date +%Y%m%d-%H%M%S; }

# Adresses MAC : elles permettent à chaque carte de recevoir la bonne configuration.
mac() { printf '52:54:00:5%s:00:%s' "$1" "$2"; }   # mac <carte> <numéro du serveur>

# graine <nom> <adresse clients> <adresse privée> <numéro> <fichier.iso> : configuration du premier démarrage
graine() {
  local d; d=$(mktemp -d)
  cat > "$d/user-data" <<EOF
#cloud-config
hostname: $1
timezone: Africa/Dakar
users:
  - name: stsadmin
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    lock_passwd: true
    ssh_authorized_keys: ["$(cat "$CLE_SSH.pub")"]
ssh_pwauth: false
disable_root: true
swap: {filename: /swapfile, size: 1073741824}
runcmd:
  - systemctl disable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
  - systemctl disable --now snapd.service snapd.socket snapd.seeded.service
EOF
  printf 'instance-id: %s\nlocal-hostname: %s\n' "$1" "$1" > "$d/meta-data"
  cat > "$d/network-config" <<EOF
version: 2
ethernets:
  internet:
    match: {macaddress: "$(mac 0 "$4")"}
    dhcp4: true
  clients:
    match: {macaddress: "$(mac 1 "$4")"}
    addresses: [$2/24]
  prive:
    match: {macaddress: "$(mac 2 "$4")"}
    addresses: [$3/24]
EOF
  cloud-localds -N "$d/network-config" "$5" "$d/user-data" "$d/meta-data"
  rm -rf "$d"
}

cle_ssh() {
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  [ -f "$CLE_SSH" ] || ssh-keygen -q -t ed25519 -N '' -C sts-admin -f "$CLE_SSH"
}
attendre_vm() {
  local h etat
  for h in nas sauv; do
    for _ in $(seq 1 60); do
      $h true 2>/dev/null && break
      # Une VM plantée ne répondra jamais : inutile d'attendre.
      etat=$(VBoxManage showvminfo "sts-$h" --machinereadable 2>/dev/null | sed -n 's/^VMState="\(.*\)"/\1/p')
      [ "$etat" = running ] || erreur "sts-$h est à l'état « $etat ». Cause dans « $DOSSIER_VM/sts-$h/Logs/VBox.log »"
      printf '.'; sleep 5
    done; echo
    $h true || erreur "sts-$h ne répond pas. Regardez « $DOSSIER_VM/sts-$h/console.log »"
    $h 'cloud-init status --wait' >/dev/null || true
    ok "sts-$h répond"
  done
}
