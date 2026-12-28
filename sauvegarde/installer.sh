#!/usr/bin/env bash
# Serveur isolé : copie ZFS chiffrée, collecte des journaux, détection par IA.
set -euo pipefail
cd "$(dirname "$0")"

echo "-- cache ZFS limité à 128 Mo"
echo "options zfs zfs_arc_max=134217728" > /etc/modprobe.d/zfs.conf
modprobe zfs; echo 134217728 > /sys/module/zfs/parameters/zfs_arc_max
disque_id() { # lien stable /dev/disk/by-id d'un disque
  local l; for l in /dev/disk/by-id/*; do [ "$(readlink -f "$l")" = "/dev/$1" ] && { echo "$l"; return; }; done; echo "/dev/$1"; }
disques_vides() { # disques entiers de la taille demandée (octets), sans partition ni système de fichiers
  local n t; lsblk -dnb -o NAME,SIZE,TYPE | awk -v s="$1" '$3=="disk" && $2==s{print $1}' |
  while read -r n; do [ "$(lsblk -n -o NAME "/dev/$n" | wc -l)" = 1 ] && [ -z "$(blkid "/dev/$n")" ] && disque_id "$n"; done; }
if ! zpool list sauvegarde >/dev/null 2>&1; then
  if ! zpool import sauvegarde 2>/dev/null; then
    mapfile -t D < <(disques_vides 32212254720)
    [ ${#D[@]} = 1 ] || { echo "1 disque vide de 30 Go attendu, ${#D[@]} trouvé(s)" >&2; exit 1; }
    zpool create -o ashift=12 -O compression=lz4 -O atime=off -O canmount=off -O mountpoint=none sauvegarde "${D[0]}"
  fi
fi

echo "-- clé de réplication (la sauvegarde va chercher les données, le NAS n'a aucun accès ici)"
install -d -m 700 /root/.ssh
[ -f /root/.ssh/replication ] || ssh-keygen -q -t ed25519 -N '' -C sts-replication -f /root/.ssh/replication
install -d /var/lib/sts /var/log/sts
install -m 755 sts-repliquer sts-restaurer /usr/local/sbin/
cat > /etc/systemd/system/sts-replication.service <<'EOF'
[Unit]
Description=Copie ZFS chiffree depuis le NAS
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/sts-repliquer
EOF
cat > /etc/systemd/system/sts-replication.timer <<'EOF'
[Timer]
OnCalendar=*:5/15
Persistent=true
[Install]
WantedBy=timers.target
EOF

echo "-- collecte des journaux du NAS"
install -m 644 rsyslog-collecte.conf /etc/rsyslog.d/10-sts.conf
install -m 644 logrotate-sts /etc/logrotate.d/sts
touch /var/log/sts/nas.log /var/log/sts/alertes.log
chown -R syslog:adm /var/log/sts; chmod 750 /var/log/sts
usermod -aG adm stsadmin   # lecture des journaux et des alertes sans sudo
systemctl restart rsyslog

echo "-- modèle d'IA"
install -d /opt/sts-ia
install -m 755 ../ia/*.py /opt/sts-ia/
cat > /etc/systemd/system/sts-ia.service <<'EOF'
[Unit]
Description=Detection d'anomalies sur les journaux du stockage
After=rsyslog.service
[Service]
ExecStart=/usr/bin/python3 -u /opt/sts-ia/detecter.py
Restart=always
MemoryMax=350M
Environment=OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
export OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
(cd /opt/sts-ia && python3 generer_journaux.py && python3 entrainer.py)

echo "-- SSH par clé uniquement et pare-feu"
printf 'PasswordAuthentication no\nPermitRootLogin no\nKbdInteractiveAuthentication no\nAllowUsers stsadmin\nMaxAuthTries 3\n' > /etc/ssh/sshd_config.d/10-sts.conf
sshd -t && systemctl reload ssh
ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null
ufw allow from 192.168.56.1 to any port 22 proto tcp >/dev/null
ufw allow in from 10.10.50.10 to 10.10.50.20 port 514 proto tcp >/dev/null
ufw --force enable >/dev/null
