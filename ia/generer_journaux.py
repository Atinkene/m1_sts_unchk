#!/usr/bin/env python3
"""Fabrique des journaux d'hopital fictifs, au meme format que ceux du NAS.

- normal.log      : 3 jours d'activite normale (entrainement)
- validation.log  : 1 jour normal (reglage du seuil)
- test.log        : 1 jour normal + attaques ; etiquettes dans test_etiquettes.csv
"""
import csv
import random
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

DOSSIER = Path(sys.argv[1] if len(sys.argv) > 1 else "/opt/sts-ia/donnees")
DOSSIER.mkdir(parents=True, exist_ok=True)
R = random.Random(2026)
POSTES = [("192.168.56.%d" % (101 + i), c, p) for i, (c, p) in enumerate(
    [("dr.ndiaye", "patients")] * 4 + [("inf.fall", "soins")] * 3 + [("adm.sow", "administration")] * 2)]
IMPORT = ("192.168.56.120", "dr.ndiaye", "patients")   # poste qui depose les images medicales


class Journal:
    def __init__(self):
        self.l = []

    def ecrire(self, t, prog, msg):
        self.l.append((t, "%s sts-nas %s: %s" % (t.isoformat(timespec="microseconds"), prog, msg)))

    def smb(self, t, poste, op, chemin, res="ok"):
        ip, compte, part = poste
        f = "/coffre/hopital/%s/%s" % (part, chemin)
        if op in ("r", "w"):
            self.ecrire(t, "smbd_audit[900]", "%s|%s|%s|openat|%s|%s|%s" % (compte, ip, part, res, op, f))
        else:
            self.ecrire(t, "smbd_audit[900]", "%s|%s|%s|%s|%s|%s" % (compte, ip, part, op, res, f))

    def echec(self, t, ip, compte):
        self.ecrire(t, "smbd[900]", r"  Auth: [SMB2,(null)] user [WORKGROUP]\[%s] at [%s] with [NTLMv2] status "
                    "[NT_STATUS_WRONG_PASSWORD] workstation [POSTE] remote host [ipv4:%s:50000] mapped to [HOPITAL]"
                    % (compte, t.strftime("%a, %d %b %Y %H:%M:%S.%f GMT"), ip))

    def volume(self, t, octets):
        self.ecrire(t, "sts-volume", "ecrit=%d lu=0" % octets)

    def sauver(self, nom):
        self.l.sort(key=lambda x: x[0])
        (DOSSIER / nom).write_text("\n".join(x[1] for x in self.l) + "\n")


def dans(t, duree=58):
    return t + timedelta(seconds=R.uniform(0, duree))


def fichier():
    return "dossier_%04d.txt" % R.randint(1, 800)


def minute_normale(j, t):
    octets = 0
    # un hopital travaille aussi la nuit, avec moins de postes actifs
    activite = 0.35 if 7 <= t.hour < 19 else 0.10
    for poste in POSTES:
        if R.random() > activite:
            continue
        for _ in range(min(25, int(R.expovariate(1 / 5)) + 1)):
            j.smb(dans(t), poste, "r", fichier())
        if R.random() < 0.5:
            for _ in range(min(15, int(R.expovariate(1 / 3)) + 1)):
                j.smb(dans(t), poste, "w", fichier()); octets += R.randint(2_000, 400_000)
        if R.random() < 0.06:
            for _ in range(R.randint(1, 3)):
                j.smb(dans(t), poste, "renameat", fichier())
        if R.random() < 0.06:
            for _ in range(R.randint(1, 4)):
                j.smb(dans(t), poste, "unlinkat", fichier())
        if R.random() < 0.03:                       # faute de frappe
            for _ in range(R.choice([1, 1, 1, 2, 2, 3])):
                j.echec(dans(t), poste[0], poste[1])
        if R.random() < 0.02:                       # clic sur un dossier non autorise
            j.smb(dans(t), poste, "r", "interdit", "fail (Permission denied)")
    if R.random() < 0.015:                          # depot legitime d'images : gros volume, sans suppression
        for i in range(R.randint(15, 80)):
            j.smb(dans(t), IMPORT, "w", "image_%d.dcm" % R.randint(1, 10**6)); octets += R.randint(500_000, 3_000_000)
    for s in (14, 29, 44, 59):
        j.volume(t + timedelta(seconds=s), octets // 4)


def normal(j, debut, jours):
    for m in range(jours * 1440):
        minute_normale(j, debut + timedelta(minutes=m))


def rancon(j, t, poste, n):
    for i in range(n):
        f, a = fichier(), dans(t, 57)
        j.smb(a, poste, "r", f)
        j.smb(a + timedelta(milliseconds=50), poste, "w", f + ".locked")
        j.smb(a + timedelta(milliseconds=90), poste, "unlinkat", f)
        if i % 4 == 0:
            j.volume(a, R.randint(8_000, 1_200_000))


J0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
a = Journal(); normal(a, J0, 3); a.sauver("normal.log")
b = Journal(); normal(b, J0 + timedelta(days=3), 1); b.sauver("validation.log")
c = Journal(); d = J0 + timedelta(days=4); normal(c, d, 1)
etiquettes = []
SCENARIOS = {
    "connexions_rapides": lambda t, ip: [c.echec(dans(t), ip, R.choice(["dr.ndiaye", "inf.fall", "admin", "root", "adm.sow"])) for _ in range(R.randint(15, 60))],
    "connexions_lentes": lambda t, ip: [c.echec(dans(t), ip, "dr.ndiaye") for _ in range(R.randint(2, 4))],
    "rancongiciel_rapide": lambda t, ip: rancon(c, t, (ip, "dr.ndiaye", "patients"), R.randint(60, 300)),
    "rancongiciel_lent": lambda t, ip: rancon(c, t, (ip, "dr.ndiaye", "patients"), R.randint(4, 10)),
}
for m, nom in zip(R.sample(range(1440), 160), list(SCENARIOS) * 40):
    t = d + timedelta(minutes=m); ip = "192.168.56.%d" % R.randint(200, 240)
    SCENARIOS[nom](t, ip); etiquettes.append((int(t.timestamp()), ip, nom))
c.sauver("test.log")
with open(DOSSIER / "test_etiquettes.csv", "w", newline="") as f:
    w = csv.writer(f); w.writerow(["debut", "adresse", "scenario"]); w.writerows(sorted(etiquettes))
print("journaux fictifs :", {n: len(x.l) for n, x in (("normal", a), ("validation", b), ("test", c))}, "lignes")
