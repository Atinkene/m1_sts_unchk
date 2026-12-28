#!/usr/bin/env bash
# Scénario 1 : essais de mots de passe sur la maquette, depuis le PC hôte.
. "$(dirname "$0")/commun.sh"
S="$RESULTATS/attaque-connexions-$(horodatage).txt"
avant=$(sauv 'wc -l < /var/log/sts/alertes.log'); debut=$(date +%s)
titre "40 mots de passe faux sur 4 comptes"
for i in $(seq 1 40); do
  u=$(printf 'dr.ndiaye\ninf.fall\nadmin\nroot' | sed -n "$((i % 4 + 1))p")
  smbclient "//$IP_NAS/patients" -m SMB3 -U "$u%faux$i" -c ls >/dev/null 2>&1 || true
  printf '\r%s essais' "$i"
done; echo
. "$RACINE/attendre-alerte.sh"; attendre_alerte "connexions suspectes" "$avant" "$debut" | tee "$S"
