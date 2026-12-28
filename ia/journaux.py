"""Lecture des journaux du NAS et calcul des variables, communs a l'entrainement et a la detection."""
import math
import re
from collections import defaultdict
from datetime import datetime

FENETRE = 60  # duree d'une fenetre d'observation, en secondes

VARIABLES = [
    "lectures",         # fichiers ouverts en lecture
    "ecritures",        # fichiers ouverts en ecriture
    "renommages",       # un rancongiciel change souvent l'extension
    "suppressions",     # et efface les originaux
    "fichiers",         # nombre de fichiers distincts touches
    "echecs_auth",      # mots de passe refuses (SMB) et connexions SSH refusees
    "comptes",          # comptes distincts dont le mot de passe a ete refuse
    "refus_acces",      # acces bloques par les droits
    "mo_ecrits",        # volume ecrit sur le stockage pendant la fenetre
]

# Deux modeles separes : une rafale d'echecs ne se noie pas dans les variables de fichiers.
FAMILLES = {
    "acces": ["echecs_auth", "comptes", "refus_acces"],
    "fichiers": ["lectures", "ecritures", "renommages", "suppressions", "fichiers", "mo_ecrits"],
}

LIGNE = re.compile(r"^(\S+) (\S+) ([\w.\-/]+)(?:\[\d+\])?: ?(.*)$")
SMB_AUTH = re.compile(r"Auth: \[.*?\] user \[[^\]]*\]\\\[([^\]]*)\].*? status \[(\w+)\].*? remote host \[ipv4:([\d.]+):")
SSH_ECHEC = re.compile(r"(?:invalid|authenticating) user (\S*) ([\d.]+) port \d+.*\[preauth\]")


def lire(ligne):
    """Transforme une ligne en (instant, adresse, compte, type, objet), ou None si elle n'est pas utile."""
    m = LIGNE.match(ligne)
    if not m:
        return None
    try:
        t = datetime.fromisoformat(m[1]).timestamp()
    except ValueError:
        return None
    prog, msg = m[3], m[4]
    if prog == "smbd_audit":
        p = msg.split("|")
        if len(p) < 5:
            return None
        compte, ip, op, res = p[0], p[1], p[3], p[4]
        if op == "openat" and len(p) >= 7:
            objet = p[6]
            if res != "ok":
                # un fichier absent n'est pas un refus : seuls les droits nous interessent
                return (t, ip, compte, "refus", objet) if "denied" in res.lower() or "not permitted" in res.lower() else None
            return (t, ip, compte, "ecriture" if p[5] == "w" else "lecture", objet)
        if res != "ok":
            return (t, ip, compte, "refus", p[-1]) if "denied" in res.lower() else None
        if op == "renameat":
            return (t, ip, compte, "renommage", p[-1])
        if op == "unlinkat":
            return (t, ip, compte, "suppression", p[-1])
        return None
    if prog == "smbd":
        m2 = SMB_AUTH.search(msg)
        if m2 and m2[2] != "NT_STATUS_OK":
            return (t, m2[3], m2[1], "echec", "")
        return None
    if prog == "sshd":
        m2 = SSH_ECHEC.search(msg)
        # Une tentative produit plusieurs lignes : seule la derniere, « [preauth] », est comptee.
        if m2:
            return (t, m2[2], m2[1], "echec", "")
        return None
    if prog == "sts-volume":
        m2 = re.search(r"ecrit=(\d+)", msg)
        return (t, None, "", "volume", int(m2[1])) if m2 else None
    return None


def variables(evenements):
    """evenements d'une fenetre -> {adresse: [valeurs dans l'ordre de VARIABLES]}"""
    parip = defaultdict(lambda: defaultdict(int))
    fichiers, comptes, volume = defaultdict(set), defaultdict(set), 0
    nom = {"lecture": "lectures", "ecriture": "ecritures", "renommage": "renommages",
           "suppression": "suppressions", "echec": "echecs_auth", "refus": "refus_acces"}
    for _, ip, compte, genre, objet in evenements:
        if genre == "volume":
            volume += objet
            continue
        parip[ip][nom[genre]] += 1
        if genre == "echec":
            comptes[ip].add(compte)
        if objet:
            fichiers[ip].add(objet)
    res = {}
    for ip, v in parip.items():
        v["fichiers"], v["comptes"] = len(fichiers[ip]), len(comptes[ip])
        # Le volume est mesure pour tout le stockage : on l'attribue aux postes qui ecrivent.
        v["mo_ecrits"] = volume / 1e6 if v["ecritures"] else 0
        res[ip] = [v[n] for n in VARIABLES]
    return res


def echelle(ligne):
    """log(1+x) : une journee chargee ne doit pas ecraser les petites valeurs."""
    return [math.log1p(x) for x in ligne]


def fenetres(lignes):
    """Decoupe un journal en fenetres fixes. Rend (debut, adresse, valeurs)."""
    paquets = defaultdict(list)
    for l in lignes:
        e = lire(l)
        if e:
            paquets[int(e[0] // FENETRE)].append(e)
    for k in sorted(paquets):
        for ip, v in variables(paquets[k]).items():
            yield k * FENETRE, ip, v
