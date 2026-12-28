#!/usr/bin/env bash
# Vérifie les droits par rôle, le chiffrement SMB et le cloisonnement réseau.
. "$(dirname "$0")/commun.sh"; charger_secrets
S="$RESULTATS/acces-$(horodatage).txt"; T=$(mktemp); echo essai > "$T"
echecs=0
verdict() { # attendu, obtenu, libellé
  if [ "$1" = "$2" ]; then printf '[CONFORME]     %-58s %s\n' "$3" "$2"; else printf '[NON CONFORME] %-58s attendu %s, obtenu %s\n' "$3" "$1" "$2"; echecs=$((echecs+1)); fi; }
lire()   { smb "$1" "$2" 'ls' >/dev/null 2>&1 && echo permis || echo refuse; }
ecrire() { local r; r=$(smb "$1" "$2" "put $T essai_$1.tmp; rm essai_$1.tmp" 2>&1 || true); case "$r" in *NT_STATUS*) echo refuse;; *) echo permis;; esac; }
port()   { timeout 4 bash -c "</dev/tcp/$1/$2" 2>/dev/null && echo ouvert || echo ferme; }
{
echo "Contrôle d'accès du $(date '+%d/%m/%Y %H:%M:%S')"
echo "-- droits par rôle"
while read -r u p l e; do
  verdict "$l" "$(lire "$u" "$p")" "$u lit $p"
  [ "$l" = permis ] && verdict "$e" "$(ecrire "$u" "$p")" "$u écrit dans $p"
done <<'EOF'
dr.ndiaye patients permis permis
dr.ndiaye soins permis refuse
dr.ndiaye administration refuse refuse
inf.fall patients permis refuse
inf.fall soins permis permis
inf.fall administration refuse refuse
adm.sow administration permis permis
adm.sow patients refuse refuse
info.diop informatique permis permis
info.diop patients refuse refuse
EOF
echo "-- chiffrement en transit"
smbclient "//$IP_NAS/patients" --client-protection=plaintext -m SMB3 -U "dr.ndiaye%${MDP_dr_ndiaye}" -c ls >/dev/null 2>&1 && r=permis || r=refuse
verdict refuse "$r" "connexion SMB sans chiffrement"
smbclient "//$IP_NAS/patients" -m NT1 -U "dr.ndiaye%${MDP_dr_ndiaye}" -c ls >/dev/null 2>&1 && r=permis || r=refuse
verdict refuse "$r" "ancien protocole SMB1"
echo "-- cloisonnement réseau vu du réseau des clients"
verdict ouvert "$(port "$IP_NAS" 445)" "SMB du NAS"
verdict ferme "$(port "$IP_SAUV" 514)" "collecte des journaux de la sauvegarde"
verdict ferme "$(port "$IP_SAUV" 445)" "partage sur la sauvegarde"
r=$(nas 'timeout 4 bash -c "</dev/tcp/10.10.50.20/22" 2>/dev/null && echo ouvert || echo ferme')
verdict ferme "$r" "SSH du NAS vers la sauvegarde"
echo "-- chiffrement au repos"
r=$(sauv 'sudo zfs get -H -o value keystatus sauvegarde/hopital')
verdict unavailable "$r" "clé de chiffrement absente de la sauvegarde"
echo "Total non conforme : $echecs"
} | tee "$S"
rm -f "$T"; echo "Résultats : $S"
grep -q 'Total non conforme : 0' "$S"
