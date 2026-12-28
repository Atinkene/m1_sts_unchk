#!/usr/bin/env bash
# Restaure les dossiers patients et vérifie leur intégrité.
# Usage : ./07-restaurer.sh local       depuis un snapshot du NAS (rapide)
#         ./07-restaurer.sh sauvegarde  depuis le serveur isolé (NAS compromis ou snapshots perdus)
. "$(dirname "$0")/commun.sh"
MODE="${1:-local}"; [[ "$MODE" =~ ^(local|sauvegarde)$ ]] || erreur "choisir local ou sauvegarde"
[ -s "$RESULTATS/snapshot-sain.txt" ] || erreur "lancez d'abord ./06-attaque-rancongiciel.sh"
SNAP=$(cat "$RESULTATS/snapshot-sain.txt"); S="$RESULTATS/restauration-$MODE-$(horodatage).txt"
if [ "$MODE" = sauvegarde ]; then
  titre "Simulation : suppression de tous les dossiers patients du NAS"
  nas 'sudo find /coffre/hopital/patients -mindepth 1 -delete; echo "fichiers restants : $(sudo ls /coffre/hopital/patients | wc -l)"'
fi
debut=$(date +%s.%N)
if [ "$MODE" = local ]; then
  titre "Restauration depuis le snapshot local $SNAP"
  # On recopie au lieu de revenir en arrière : les traces de l'attaque restent dans les snapshots.
  nas "sudo rsync -aAX --delete /coffre/hopital/patients/.zfs/snapshot/$SNAP/ /coffre/hopital/patients/"
else
  titre "Restauration depuis le serveur isolé, copie $SNAP"
  nas 'sudo zfs list coffre/restauration >/dev/null 2>&1 && sudo zfs destroy -r coffre/restauration || true'
  sauv "sudo /usr/local/sbin/sts-restaurer $SNAP"
  nas 'sudo zfs load-key -L file:///root/cles/hopital.key coffre/restauration && sudo zfs mount coffre/restauration && sudo zfs mount coffre/restauration/patients'
  nas 'sudo rsync -aAX --delete /coffre/restauration/patients/ /coffre/hopital/patients/'
fi
fin=$(date +%s.%N)
nas 'sudo bash -c "cd /coffre/hopital/patients && find . -type f -print0 | sort -z | xargs -0 sha256sum"' > "$RESULTATS/empreintes-apres.txt"
{
  echo "Restauration : $MODE, copie $SNAP, $(date '+%d/%m/%Y %H:%M')"
  awk -v a="$debut" -v b="$fin" 'BEGIN{printf "Durée : %.1f s\n", b-a}'
  echo "Fichiers avant l'attaque : $(wc -l < "$RESULTATS/empreintes-avant.txt"), après restauration : $(wc -l < "$RESULTATS/empreintes-apres.txt")"
  if cmp -s "$RESULTATS/empreintes-avant.txt" "$RESULTATS/empreintes-apres.txt"; then echo "Intégrité SHA-256 : identique pour tous les fichiers"
  else echo "Intégrité SHA-256 : DIFFÉRENCES"; fi
} | tee "$S"
[ "$MODE" = local ] || nas 'sudo zfs destroy -r coffre/restauration'
sauv 'sudo rm -f /var/lib/sts/gel'
cmp -s "$RESULTATS/empreintes-avant.txt" "$RESULTATS/empreintes-apres.txt"
