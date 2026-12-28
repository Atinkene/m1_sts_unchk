#!/usr/bin/env bash
# Coupe un disque du RAID-Z1, abîme son contenu, puis laisse ZFS le réparer.
. "$(dirname "$0")/commun.sh"
S="$RESULTATS/panne-disque-$(horodatage).txt"
nas 'sudo bash -s' <<'EOF' | tee "$S"
set -euo pipefail
B=/coffre/hopital
somme() { find $B -type f -print0 | sort -z | xargs -0 cat | sha256sum | cut -c1-16; }
[ "$(zpool get -H -o value health coffre)" = ONLINE ] || { echo "le pool n'est pas sain, arrêt"; exit 1; }
DISQUE=$(zpool status -P coffre | awk '$1 ~ /^\/dev\//{print $1}' | tail -1)
a=$(somme); echo "Avant : pool $(zpool get -H -o value health coffre), empreinte $a"
zpool offline coffre "$DISQUE"
echo "Panne de $(basename "$DISQUE") : pool $(zpool get -H -o value health coffre), empreinte $(somme) (données toujours lisibles)"
# On écrit au milieu de la partition ZFS, sans toucher aux étiquettes placées aux extrémités.
dd if=/dev/urandom of="$DISQUE" bs=1M seek=8 count=300 conv=fsync,notrunc status=none
debut=$(date +%s.%N)
zpool online coffre "$DISQUE"; zpool wait -t resilver coffre
zpool scrub -w coffre
awk -v a="$debut" -v b="$(date +%s.%N)" 'BEGIN{printf "Réparation et vérification : %.1f s\n", b-a}'
zpool status coffre | grep -E 'scan:|errors:|raidz1|ata-|virtio-|scsi-|sd[a-z]'
zpool clear coffre
b=$(somme); echo "Après : pool $(zpool get -H -o value health coffre), empreinte $b"
[ "$a" = "$b" ] && echo "RÉSULTAT : aucune donnée perdue" || { echo "RÉSULTAT : données modifiées"; exit 1; }
EOF
