#!/usr/bin/env bash
# Rassemble l'état du système et les journaux de test pour le rapport.
. "$(dirname "$0")/commun.sh"
P="$RESULTATS/preuves-$(horodatage)"; mkdir -p "$P"
cp "$RESULTATS"/*.txt "$RESULTATS"/*.csv "$P/" 2>/dev/null || true
nas  'sudo zpool status; sudo zfs list -r -o name,used,quota,encryption,compressratio coffre; sudo zfs list -t snapshot -r coffre/hopital | tail -20; sudo ufw status; sudo smbstatus -b; systemctl list-timers "sts-*" --no-pager; free -m' > "$P/etat-nas.txt" 2>&1
sauv 'sudo zpool status; sudo zfs list -r -o name,used,encryption,keystatus,readonly sauvegarde; sudo zfs list -t snapshot -d 1 sauvegarde/hopital | tail -20; sudo ufw status; systemctl status sts-ia --no-pager; sudo journalctl -u sts-replication -o cat | grep ^copie; free -m' > "$P/etat-sauvegarde.txt" 2>&1
sauv 'cat /opt/sts-ia/evaluation.json' > "$P/evaluation-ia.json"
sauv 'cat /var/log/sts/alertes.log' > "$P/alertes.log"
sauv 'tail -n 3000 /var/log/sts/nas.log' > "$P/journal-nas-extrait.log"
mkdir -p "$RACINE/donnees-test"   # jeu de journaux fictifs, a joindre au depot de code
sauv 'tar czf - -C /opt/sts-ia donnees evaluation.json' | tar xzf - -C "$RACINE/donnees-test" && gzip -f "$RACINE"/donnees-test/donnees/*.log
tar czf "$P.tar.gz" -C "$RESULTATS" "$(basename "$P")"
ok "Archive des preuves : $P.tar.gz"
