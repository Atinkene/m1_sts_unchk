#!/usr/bin/env bash
# Serveur de stockage : ZFS chiffré, Samba par rôle, audit, journaux centralisés, pare-feu.
set -euo pipefail
cd "$(dirname "$0")"

echo "-- mémoire réservée au cache ZFS : 256 Mo"
echo "options zfs zfs_arc_max=268435456" > /etc/modprobe.d/zfs.conf
modprobe zfs; echo 268435456 > /sys/module/zfs/parameters/zfs_arc_max

echo "-- pool RAID-Z1 sur trois disques"
disque_id() { # lien stable /dev/disk/by-id d'un disque
  local l; for l in /dev/disk/by-id/*; do [ "$(readlink -f "$l")" = "/dev/$1" ] && { echo "$l"; return; }; done; echo "/dev/$1"; }
disques_vides() { # disques entiers de la taille demandée (octets), sans partition ni système de fichiers
  local n t; lsblk -dnb -o NAME,SIZE,TYPE | awk -v s="$1" '$3=="disk" && $2==s{print $1}' |
  while read -r n; do [ "$(lsblk -n -o NAME "/dev/$n" | wc -l)" = 1 ] && [ -z "$(blkid "/dev/$n")" ] && disque_id "$n"; done; }
if ! zpool list coffre >/dev/null 2>&1; then
  if ! zpool import coffre 2>/dev/null; then
    mapfile -t D < <(disques_vides 10737418240)
    [ ${#D[@]} = 3 ] || { echo "3 disques vides de 10 Go attendus, ${#D[@]} trouvés" >&2; exit 1; }
    zpool create -o ashift=12 -O compression=lz4 -O atime=off -O acltype=posixacl -O xattr=sa \
      -O mountpoint=/coffre coffre raidz1 "${D[@]}"
  fi
fi

echo "-- jeu de données chiffré en AES-256-GCM"
install -d -m 700 /root/cles
[ -f /root/cles/hopital.key ] || (umask 077; openssl rand -out /root/cles/hopital.key 32)
if ! zfs list coffre/hopital >/dev/null 2>&1; then
  zfs create -o encryption=aes-256-gcm -o keyformat=raw -o keylocation=file:///root/cles/hopital.key coffre/hopital
fi
creer() { zfs list "coffre/hopital/$1" >/dev/null 2>&1 || zfs create "coffre/hopital/$1"; zfs set quota="$2" "coffre/hopital/$1"; }
creer patients 6G; creer soins 3G; creer administration 3G; creer informatique 1G
cat > /etc/systemd/system/zfs-cle.service <<'EOF'
[Unit]
Description=Chargement de la cle de chiffrement ZFS
After=zfs-import.target
Before=zfs-mount.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/zfs load-key -a
[Install]
WantedBy=zfs-mount.service
EOF

echo "-- rôles et comptes"
for g in medecins infirmiers administration informatique; do getent group $g >/dev/null || groupadd $g; done
compte() { id "$1" >/dev/null 2>&1 || useradd -M -s /usr/sbin/nologin "$1"; usermod -G "$2" "$1"; }
compte dr.ndiaye medecins; compte inf.fall infirmiers; compte adm.sow administration; compte info.diop informatique
B=/coffre/hopital
chmod 711 /coffre $B
droits() { chown "root:$2" "$B/$1"; chmod 2770 "$B/$1"; setfacl -b "$B/$1"; setfacl -m "g:$2:rwx,d:g:$2:rwx,d:o::---" "$B/$1"; }
droits patients medecins;       setfacl -m g:infirmiers:rx,d:g:infirmiers:rx "$B/patients"
droits soins infirmiers;        setfacl -m g:medecins:rx,d:g:medecins:rx "$B/soins"
droits administration administration
droits informatique informatique

echo "-- Samba"
install -m 644 smb.conf /etc/samba/smb.conf
testparm -s >/dev/null 2>&1 || { testparm -s; exit 1; }
systemctl disable --now nmbd.service >/dev/null 2>&1 || true
systemctl enable smbd >/dev/null 2>&1; systemctl restart smbd

echo "-- snapshots automatiques et mesure du volume écrit"
install -m 755 sts-snapshot sts-volume sts-replic-distant /usr/local/sbin/
install -d /var/lib/sts
cat > /etc/systemd/system/sts-snapshot.service <<'EOF'
[Unit]
Description=Snapshot ZFS de l'hopital
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/sts-snapshot
EOF
cat > /etc/systemd/system/sts-snapshot.timer <<'EOF'
[Timer]
OnCalendar=*:0/15
[Install]
WantedBy=timers.target
EOF
cat > /etc/systemd/system/sts-volume.service <<'EOF'
[Unit]
Description=Mesure du volume lu et ecrit
After=zfs-mount.service
[Service]
ExecStart=/usr/local/sbin/sts-volume
Restart=always
[Install]
WantedBy=multi-user.target
EOF

echo "-- accès du serveur de sauvegarde : une seule commande autorisée"
id replic >/dev/null 2>&1 || useradd -m -s /bin/bash replic
install -d -m 700 -o replic -g replic ~replic/.ssh
echo "from=\"10.10.50.20\",restrict,command=\"sudo /usr/local/sbin/sts-replic-distant\" $CLE_REPLIC" > ~replic/.ssh/authorized_keys
chown replic: ~replic/.ssh/authorized_keys; chmod 600 ~replic/.ssh/authorized_keys
cat > /etc/sudoers.d/replic <<'EOF'
Defaults:replic env_keep += "SSH_ORIGINAL_COMMAND"
replic ALL=(root) NOPASSWD: /usr/local/sbin/sts-replic-distant ""
EOF
chmod 440 /etc/sudoers.d/replic; visudo -cf /etc/sudoers.d/replic >/dev/null

echo "-- audit du système"
install -m 640 audit.rules /etc/audit/rules.d/sts.rules
sed -i 's/^active *=.*/active = yes/' /etc/audit/plugins.d/syslog.conf
sed -i 's/^args *=.*/args = LOG_INFO LOG_LOCAL6/' /etc/audit/plugins.d/syslog.conf
augenrules --load >/dev/null 2>&1 || true
systemctl restart auditd

echo "-- envoi des journaux vers le serveur de surveillance"
install -m 644 rsyslog-nas.conf /etc/rsyslog.d/60-sts.conf
# Sinon « message repeated N times » masquerait le nombre reel d'operations a l'IA.
sed -i "s/^\$RepeatedMsgReduction.*/\$RepeatedMsgReduction off/" /etc/rsyslog.conf
systemctl restart rsyslog

echo "-- SSH par clé uniquement et pare-feu"
printf 'PasswordAuthentication no\nPermitRootLogin no\nKbdInteractiveAuthentication no\nAllowUsers stsadmin replic\nMaxAuthTries 3\n' > /etc/ssh/sshd_config.d/10-sts.conf
sshd -t && systemctl reload ssh
ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw default allow outgoing >/dev/null
ufw allow from 192.168.56.0/24 to any port 445 proto tcp >/dev/null
ufw allow from 192.168.56.1 to any port 22 proto tcp >/dev/null
ufw allow in from 10.10.50.20 to 10.10.50.10 port 22 proto tcp >/dev/null
ufw --force enable >/dev/null

systemctl daemon-reload
systemctl enable zfs-cle.service >/dev/null 2>&1
systemctl enable --now sts-snapshot.timer sts-volume.service >/dev/null 2>&1
systemctl restart sts-volume.service
/usr/local/sbin/sts-snapshot
zpool status -x; zfs list -r -o name,used,quota,encryption,mounted coffre
