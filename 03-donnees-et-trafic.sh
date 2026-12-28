#!/usr/bin/env bash
# Dépose 300 dossiers patients FICTIFS puis simule une activité normale.
# Usage : ./03-donnees-et-trafic.sh [durée du trafic en minutes, 3 par défaut]
. "$(dirname "$0")/commun.sh"; charger_secrets
MINUTES="${1:-3}"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT

titre "Création des dossiers fictifs"
python3 - "$D" <<'EOF'
import random, sys
from pathlib import Path
R = random.Random(1); d = Path(sys.argv[1])
for s in ("patients", "soins", "administration"): (d / s).mkdir()
prenoms = ["Awa", "Moussa", "Fatou", "Ibrahima", "Aminata", "Ousmane", "Mariama", "Cheikh", "Ndeye", "Abdou"]
noms = ["Diop", "Ndiaye", "Fall", "Sow", "Diallo", "Sarr", "Gueye", "Ba", "Faye", "Sane"]
diag = ["paludisme simple", "hypertension", "diabete de type 2", "fracture du radius", "suivi de grossesse", "asthme"]
for i in range(1, 301):
    qui = f"{R.choice(prenoms)} {R.choice(noms)}"
    (d / "patients" / f"dossier_{i:04d}.txt").write_text(
        f"DOSSIER FICTIF {i:04d}\nPatient : {qui}\nAge : {R.randint(1, 90)}\nDiagnostic : {R.choice(diag)}\n"
        + "".join(f"Consultation {k} : tension {R.randint(9, 17)}/{R.randint(5, 10)}, temperature {R.uniform(36, 40):.1f}\n" for k in range(R.randint(20, 400))))
    if i <= 60: (d / "soins" / f"fiche_{i:04d}.txt").write_text(f"FICHE FICTIVE\nPatient : {qui}\nSoin : pansement, prise de constantes\n")
    if i <= 40: (d / "administration" / f"facture_{i:04d}.txt").write_text(f"FACTURE FICTIVE {i}\nMontant : {R.randint(2, 200) * 1000} FCFA\n")
EOF
envoyer() { smb "$1" "$2" "lcd $D/$2; prompt OFF; mput *" >/dev/null 2>&1 || erreur "dépôt dans $2 refusé"; ok "$2 : $(ls "$D/$2" | wc -l) fichiers déposés par $1"; }
envoyer dr.ndiaye patients; envoyer inf.fall soins; envoyer adm.sow administration

titre "Activité normale pendant $MINUTES minute(s)"
fin=$((SECONDS + MINUTES*60)); n=0
while [ $SECONDS -lt $fin ]; do
  i=$(printf '%04d' $((RANDOM % 300 + 1))); k=$(printf '%04d' $((RANDOM % 60 + 1)))
  smb dr.ndiaye patients "get dossier_$i.txt $D/lu.txt" >/dev/null 2>&1
  [ $((RANDOM % 3)) = 0 ] && { echo "Consultation ajoutee : etat stable" >> "$D/lu.txt"; smb dr.ndiaye patients "put $D/lu.txt dossier_$i.txt" >/dev/null 2>&1; }
  smb inf.fall soins "get fiche_$k.txt $D/lu2.txt" >/dev/null 2>&1
  n=$((n+1)); printf '\r%s consultations simulées' "$n"; sleep $((RANDOM % 6 + 4))
done
echo; ok "activité normale terminée"
