#!/usr/bin/env python3
"""Surveille les journaux du NAS en continu et declenche les alertes."""
import json
import os
import subprocess
import syslog
import time
from datetime import datetime
from pathlib import Path

import joblib
import numpy as np

from journaux import FENETRE, VARIABLES, echelle, lire, variables

ICI = Path(__file__).resolve().parent
JOURNAL, ALERTES = "/var/log/sts/nas.log", "/var/log/sts/alertes.log"
PAUSE, SILENCE = 10, 300   # analyse toutes les 10 s ; une meme alerte n'est pas repetee pendant 5 min

M = joblib.load(ICI / "modele.joblib")


def derniere_copie_avant(t):
    """Derniere copie anterieure au debut de l'attaque : le point de restauration conseille."""
    r = subprocess.run(["zfs", "list", "-Hp", "-t", "snapshot", "-d", "1", "-o", "name,creation", "-s", "creation",
                        "sauvegarde/hopital"], capture_output=True, text=True)
    noms = [l.split("\t") for l in r.stdout.splitlines()]
    noms = [n.split("@")[1] for n, c in noms if int(c) < t]
    return noms[-1] if noms else None


def alerter(ip, brut, x, famille, score, debut, evenements):
    # Les variables les plus eloignees de l'activite normale expliquent l'alerte.
    z = (x - M["moyenne"]) / M["ecart"]
    cols = sorted(M["modeles"][famille]["colonnes"], key=lambda i: -z[i])
    ordre = [i for i in cols if z[i] > 2][:4] or cols[:1]
    causes = {VARIABLES[i]: round(float(brut[i]), 1) for i in ordre}
    d = dict(zip(VARIABLES, brut))
    if famille == "acces" and d["echecs_auth"]:
        genre = "connexions suspectes"
    elif famille == "fichiers" and d["ecritures"] and d["suppressions"] + d["renommages"]:
        genre = "ecritures massives (type rancongiciel)"
    else:
        genre = "activite inhabituelle"
    a = {"date": datetime.now().astimezone().isoformat(timespec="seconds"), "alerte": genre, "adresse": ip,
         "comptes": sorted({e[2] for e in evenements if e[1] == ip and e[2]
                            and (famille == "fichiers" or e[3] in ("echec", "refus"))})[:6],
         "score": round(float(score), 3), "seuil": round(M["modeles"][famille]["seuil"], 3), "causes": causes}
    if genre.startswith("ecritures"):
        a["restaurer_depuis"] = derniere_copie_avant(debut)
        Path("/var/lib/sts/gel").touch()      # suspend l'effacement des anciennes copies
        a["anciennes_copies"] = "gelees"
    return a


def suivre():
    """Rend les nouvelles lignes du journal, meme apres une rotation du fichier."""
    f = open(JOURNAL, errors="replace"); f.seek(0, os.SEEK_END)
    reste = ""
    while True:
        bloc = f.read()
        if bloc:
            lignes = (reste + bloc).split("\n"); reste = lignes.pop()
            yield lignes
        else:
            try:
                if os.stat(JOURNAL).st_ino != os.fstat(f.fileno()).st_ino:
                    f.close(); f = open(JOURNAL, errors="replace"); reste = ""
                    continue
            except FileNotFoundError:
                pass
            yield []


syslog.openlog("sts-ia", 0, syslog.LOG_DAEMON)
print("surveillance active")
recents, deja = [], {}
for lignes in suivre():
    recents += [e for e in map(lire, lignes) if e]
    if recents:
        fin = max(e[0] for e in recents)       # horloge du NAS, pour ne pas dependre d'un decalage
        recents = [e for e in recents if e[0] > fin - FENETRE]
        parip = variables(recents)
        if parip and lignes:
            ips = list(parip)
            X = np.array([echelle(parip[i]) for i in ips])
            trouvees = []
            for famille, m in M["modeles"].items():
                scores = -m["foret"].score_samples(X[:, m["colonnes"]])
                trouvees += [(ip, x, famille, s) for ip, x, s in zip(ips, X, scores) if s > m["seuil"]]
            for ip, x, famille, s in trouvees:
                a = alerter(ip, parip[ip], x, famille, s, fin - FENETRE, recents)
                cle = (ip, a["alerte"])
                if time.time() - deja.get(cle, 0) < SILENCE:
                    continue
                deja[cle] = time.time()
                texte = json.dumps(a, ensure_ascii=False)
                with open(ALERTES, "a") as f:
                    f.write(texte + "\n")
                syslog.syslog(syslog.LOG_ALERT, texte)
                print("ALERTE", texte)
    time.sleep(PAUSE)
