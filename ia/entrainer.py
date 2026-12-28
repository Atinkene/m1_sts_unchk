#!/usr/bin/env python3
"""Entraine les deux Isolation Forest, regle les seuils et mesure la qualite.

Un modele observe les acces (echecs, comptes essayes, refus), l'autre les fichiers.
Un peu de bruit uniforme est ajoute a l'entrainement : sans lui, une valeur jamais vue
(60 echecs) recoit le meme score que la plus grande valeur connue (3 echecs), et
l'attaque par mot de passe passe inapercue. L'etude « sans_bruit » le mesure.
"""
import csv
import json
import sys
from collections import defaultdict
from pathlib import Path

import joblib
import numpy as np
from sklearn.ensemble import IsolationForest
from sklearn.metrics import precision_recall_fscore_support, roc_auc_score

from journaux import FAMILLES, VARIABLES, echelle, fenetres

ICI = Path(__file__).resolve().parent
D = Path(sys.argv[1]) if len(sys.argv) > 1 else ICI / "donnees"
FAUX_POSITIFS_VISES = 0.002   # 0,2 % des fenetres normales, partages entre les deux modeles
BRUIT = 0.02                  # part de points de bruit ajoutes a l'entrainement


def charger(nom):
    with open(D / nom) as f:
        return list(fenetres(f))


def matrice(fen):
    return np.array([echelle(v) for _, _, v in fen])


def regles(v):
    """Point de comparaison : deux seuils fixes, sans apprentissage."""
    d = dict(zip(VARIABLES, v))
    return d["echecs_auth"] >= 5 or (d["ecritures"] >= 20 and d["suppressions"] + d["renommages"] >= 20)


normal, valid, test = charger("normal.log"), charger("validation.log"), charger("test.log")
X, V, T = matrice(normal), matrice(valid), matrice(test)


def ajouter_bruit(X):
    """Melange des lignes normales dont certaines variables prennent une valeur au hasard."""
    rng = np.random.default_rng(42)
    base = X[rng.integers(0, len(X), int(BRUIT * len(X)))].copy()
    hasard = rng.random(base.shape) * np.maximum(X.max(0), np.log1p(100))
    return np.vstack([X, np.where(rng.random(base.shape) < 0.4, hasard, base)])


def entrainer(Z):
    m = {}
    for nom, variables in FAMILLES.items():
        cols = [VARIABLES.index(v) for v in variables]
        foret = IsolationForest(n_estimators=200, max_samples=1024, random_state=42).fit(Z[:, cols])
        seuil = float(np.quantile(-foret.score_samples(V[:, cols]), 1 - FAUX_POSITIFS_VISES / len(FAMILLES)))
        m[nom] = {"foret": foret, "colonnes": cols, "seuil": seuil}
    return m


def ecarts(m, Z):
    """Score moins seuil, au plus fort des deux modeles : positif = anomalie."""
    return np.max([-f["foret"].score_samples(Z[:, f["colonnes"]]) - f["seuil"] for f in m.values()], axis=0)


modeles = entrainer(ajouter_bruit(X))

vrai = {(int(r["debut"]), r["adresse"]): r["scenario"] for r in csv.DictReader(open(D / "test_etiquettes.csv"))}
scores = ecarts(modeles, T)
y = np.array([(t, ip) in vrai for t, ip, _ in test])


def mesures(pred):
    p, r, f, _ = precision_recall_fscore_support(y, pred, average="binary", zero_division=0)
    parsc = defaultdict(list)
    for (t, ip, _), ok in zip(test, pred):
        if (t, ip) in vrai:
            parsc[vrai[(t, ip)]].append(bool(ok))
    return {"precision": round(float(p), 3), "rappel": round(float(r), 3), "f1": round(float(f), 3),
            "faux_positifs": int((pred & ~y).sum()), "faux_negatifs": int((~pred & y).sum()),
            "rappel_par_scenario": {k: round(float(np.mean(v)), 3) for k, v in sorted(parsc.items())}}


res = {
    "fenetres": {"entrainement": len(normal), "validation": len(valid), "test_normales": int((~y).sum()), "test_attaques": int(y.sum())},
    "seuils": {n: round(m["seuil"], 4) for n, m in modeles.items()},
    "isolation_forest": {**mesures(scores > 0), "auc": round(float(roc_auc_score(y, scores)), 3)},
    "isolation_forest_sans_bruit": mesures(ecarts(entrainer(X), T) > 0),
    "regles_fixes": mesures(np.array([regles(v) for _, _, v in test])),
}
(ICI / "evaluation.json").write_text(json.dumps(res, indent=2, ensure_ascii=False))
joblib.dump({"modeles": modeles, "moyenne": X.mean(0), "ecart": X.std(0) + 0.1}, ICI / "modele.joblib")
print(json.dumps(res, indent=2, ensure_ascii=False))
