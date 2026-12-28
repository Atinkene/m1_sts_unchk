#!/usr/bin/env bash
# Débits avec et sans chiffrement ZFS, mesurés dans le NAS avec fio (3 passages, médiane). Environ 5 à 10 minutes.
. "$(dirname "$0")/commun.sh"
S="$RESULTATS/performances-$(horodatage).csv"
PASSAGES="${PASSAGES:-3}"; TAILLE="${TAILLE:-512}"
titre "Mesures fio sur $TAILLE Mo, $PASSAGES passage(s)"
nas "sudo PASSAGES=$PASSAGES TAILLE=$TAILLE bash -s" <<'EOF' | tee "$S"
set -euo pipefail
nettoyer() { zfs destroy -r coffre/essai-clair 2>/dev/null || true; zfs destroy -r coffre/essai-chiffre 2>/dev/null || true; }
trap nettoyer EXIT; nettoyer
zfs create -o compression=off coffre/essai-clair
zfs create -o compression=off -o encryption=aes-256-gcm -o keyformat=raw -o keylocation=file:///root/cles/hopital.key coffre/essai-chiffre
systemctl stop sts-snapshot.timer
mesurer() { # jeu, test, options...
  local jeu=$1 nom=$2; shift 2
  # Démontage : vide le cache, sinon la lecture mesurerait la mémoire et non les disques.
  zfs unmount "coffre/$jeu"; zfs mount "coffre/$jeu"
  fio --name=t --directory="/coffre/$jeu" --filename=f --size="${TAILLE}M" --ioengine=psync --end_fsync=1 --refill_buffers \
      --output-format=json "$@" | python3 -c '
import json,sys
j=json.load(sys.stdin)["jobs"][0]; r=j["read"]; w=j["write"]
print("%.1f,%.0f" % ((r["bw"]+w["bw"])/1024, r["iops"]+w["iops"]))'
}
echo "test,chiffrement,passage,Mio_s,iops"
for p in $(seq "$PASSAGES"); do for j in essai-clair essai-chiffre; do
  c=non; [ $j = essai-chiffre ] && c=oui
  echo "ecriture_sequentielle,$c,$p,$(mesurer $j e --rw=write --bs=1M)"
  echo "lecture_sequentielle,$c,$p,$(mesurer $j l --rw=read --bs=1M)"
  echo "aleatoire_4k_70_30,$c,$p,$(mesurer $j a --rw=randrw --rwmixread=70 --bs=4k --runtime=15 --time_based)"
done; done
systemctl start sts-snapshot.timer
EOF
python3 - "$S" <<'EOF' | tee "${S%.csv}.txt"
import csv, statistics as st, sys
d = {}
for r in csv.DictReader(open(sys.argv[1])): d.setdefault(r["test"], {}).setdefault(r["chiffrement"], []).append(float(r["Mio_s"]))
print("%-24s %14s %14s %8s" % ("Test (médiane, Mio/s)", "sans chiffr.", "avec chiffr.", "écart"))
for t, v in d.items():
    a, b = st.median(v["non"]), st.median(v["oui"]); print("%-24s %14.1f %14.1f %+7.1f%%" % (t, a, b, (b - a) / a * 100))
EOF
