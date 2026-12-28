#!/usr/bin/env bash
# Installe et configure les deux serveurs. Peut être relancé sans risque.
. "$(dirname "$0")/commun.sh"
cd "$RACINE"
if [ ! -f "$SECRETS" ]; then
  umask 077
  for u in dr.ndiaye inf.fall adm.sow info.diop; do
    echo "MDP_${u//./_}=$(openssl rand -hex 8)"
  done > "$SECRETS"
fi
charger_secrets

titre "Copie des fichiers"
tar cz nas      | nas  'rm -rf ~/sts && mkdir ~/sts && tar xz -C ~/sts'
tar cz sauvegarde ia | sauv 'rm -rf ~/sts && mkdir ~/sts && tar xz -C ~/sts'
ok "copiés"

# Les deux serveurs téléchargent leurs paquets en même temps : c'est l'étape longue.
titre "Installation des paquets (5 à 20 minutes selon la connexion)"
PREP='sudo cloud-init status --wait >/dev/null; export DEBIAN_FRONTEND=noninteractive; sudo apt-get -q update && sudo -E apt-get -q install -y --no-install-recommends'
nas  "$PREP zfsutils-linux samba samba-vfs-modules smbclient acl auditd rsyslog ufw fio python3 rsync" > "$RESULTATS/paquets-nas.log" 2>&1 & p1=$!
sauv "$PREP zfsutils-linux rsyslog ufw python3-sklearn python3-joblib" > "$RESULTATS/paquets-sauv.log" 2>&1 & p2=$!
wait $p1 || erreur "paquets du NAS : voir resultats/paquets-nas.log"
wait $p2 || erreur "paquets de la sauvegarde : voir resultats/paquets-sauv.log"
ok "paquets installés"

titre "Serveur de sauvegarde et de surveillance"
sauv 'sudo bash ~/sts/sauvegarde/installer.sh'
CLE_REPLIC="$(sauv 'sudo cat /root/.ssh/replication.pub')"

titre "Serveur de stockage"
nas "sudo CLE_REPLIC='$CLE_REPLIC' bash ~/sts/nas/installer.sh"
for u in dr_ndiaye inf_fall adm_sow info_diop; do
  v="MDP_$u"; printf '%s\n%s\n' "${!v}" "${!v}" | nas "sudo smbpasswd -s -a ${u/_/.} >/dev/null"
done
ok "comptes Samba créés (mots de passe dans secrets.env)"

titre "Copie de la clé de chiffrement hors du NAS"
mkdir -p cles; chmod 700 cles 2>/dev/null || true   # sans effet sur un disque exFAT ou FAT
nas 'sudo base64 /root/cles/hopital.key' > cles/hopital.key.b64; chmod 600 cles/hopital.key.b64 2>/dev/null || true
ok "cles/hopital.key.b64 : sans elle, la sauvegarde est illisible si le NAS est détruit"

titre "Première sauvegarde"
sauv 'sudo systemctl start sts-replication.service && sudo systemctl enable --now sts-replication.timer sts-ia.service 2>/dev/null && sudo systemctl restart sts-ia.service'
sauv 'sudo zfs list -r -t filesystem -o name,used,encryption,keystatus,readonly sauvegarde'
echo; ok "Maquette en service : lancez ./03-donnees-et-trafic.sh"
