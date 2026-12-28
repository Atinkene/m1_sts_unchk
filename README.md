# Stockage sécurisé d'un hôpital : maquette

Projet de fin de module « Systèmes et Technologies de Stockage », UNCHK. Données patients **fictives**.

```
PC hôte (client et administration, 192.168.56.1)
   |  réseau clients 192.168.56.0/24 : SMB3 chiffré (445), SSH par clé (22)
   v
sts-nas  192.168.56.10                          sts-sauv  192.168.56.20
  ZFS RAID-Z1 (3 x 10 Go), AES-256-GCM            copie ZFS toujours chiffrée, sans la clé
  Samba par rôle, quotas, snapshots 15 min        collecte des journaux
  auditd                                          IA : 2 Isolation Forest, alertes
   |        10.10.50.10                            10.10.50.20        ^
   +------------ réseau privé sts-prive (VirtualBox) -----------------+
        journaux : le NAS envoie         copies : la sauvegarde vient les chercher
```

Chaque VM a aussi une carte NAT, utilisée seulement pour télécharger les paquets.

## Installation

```bash
sudo apt install -y virtualbox qemu-utils cloud-image-utils smbclient
./00-verifier.sh          # contrôle le PC, ne modifie rien
./01-creer-vms.sh         # réseaux + 2 VM Ubuntu Server 24.04 (1 Go, 1 cœur chacune)
./02-deployer.sh          # ZFS, Samba, sauvegarde, journaux, IA
```

## Démonstration et tests

| Script | Rôle | Critère du sujet |
|---|---|---|
| `03-donnees-et-trafic.sh` | 300 dossiers fictifs et activité normale | |
| `04-tester-acces.sh` | droits par rôle, chiffrement, cloisonnement | Sécurité |
| `05-attaque-connexions.sh` | 40 mots de passe faux, attente de l'alerte | IA |
| `06-attaque-rancongiciel.sh` | dossiers remplacés par des `.locked`, attente de l'alerte | IA |
| `07-restaurer.sh local` | restauration depuis un snapshot, contrôle SHA-256 | Sauvegarde et reprise |
| `07-restaurer.sh sauvegarde` | restauration depuis le serveur isolé | Sauvegarde et reprise |
| `08-performances.sh` | débits `fio` avec et sans chiffrement | Tests |
| `09-panne-disque.sh` | perte puis réparation d'un disque | Fiabilité |
| `10-collecter-preuves.sh` | archive des résultats pour le rapport | Documentation |

Sur un disque externe (NTFS, exFAT), lancez les scripts avec `bash 00-verifier.sh` au lieu de `./00-verifier.sh`.

Les résultats sont écrits dans `resultats/`. `demarrer.sh` et `arreter.sh` gèrent les VM.

## Vidéo de démonstration (5 minutes au plus)

Répétez une fois, puis attendez 5 minutes : l'IA ne répète pas une même alerte avant ce délai.

| Durée | À montrer | À dire |
|---|---|---|
| 0:00 à 0:40 | schéma logique | le besoin de l'hôpital et les deux serveurs |
| 0:40 à 1:40 | `./04-tester-acces.sh` | droits par rôle, chiffrement, cloisonnement |
| 1:40 à 2:20 | `./05-attaque-connexions.sh` | alerte et causes données par l'IA |
| 2:20 à 3:40 | `./06-attaque-rancongiciel.sh` | fichiers `.locked`, alerte, copie saine proposée |
| 3:40 à 4:30 | `./07-restaurer.sh local` | durée et intégrité SHA-256 |
| 4:30 à 5:00 | limites | bascule manuelle, attaques lentes non détectées |

## Dépannage

| Symptôme | Solution |
|---|---|
| `/dev/vboxdrv` absent | `sudo modprobe vboxdrv` ; si « Key was rejected », désactiver Secure Boot ou enregistrer la clé MOK |
| « AMD-V is being used by another hypervisor » | `sudo modprobe -r kvm_amd kvm` |
| `VERR_VMM_SET_JMP_ABORTED_RESUME` | VirtualBox 6.1 est incompatible avec le noyau : installer `virtualbox-7.1` depuis le dépôt d'Oracle |
| Une VM ne répond pas | lire `~/VirtualBox VMs/sts-nas/console.log` |
| Installation interrompue | relancer le même script, il reprend où il en était |
| Pas de nouvelle alerte | une même alerte n'est répétée qu'après 5 minutes |
| Suivre les alertes en direct | `ssh -i ~/.ssh/sts_ed25519 stsadmin@192.168.56.20 tail -f /var/log/sts/alertes.log` |

## Limites assumées

- Un seul NAS : la sauvegarde protège les données, mais ne maintient pas le service pendant une panne.
- La clé de chiffrement est sur le NAS, pour qu'il redémarre seul. Le chiffrement protège donc un disque volé ou la copie, pas un NAS dont l'attaquant est administrateur.
- Les journaux circulent en clair sur le réseau privé. En production : TLS.
- L'IA est entraînée sur des journaux fabriqués. Elle rate une attaque très lente, voir `ia/entrainer.py`.
- `secrets.env` et `cles/` ne doivent jamais être déposés dans le dépôt de code (`.gitignore` les exclut).
# m1_sts_unchk
# m1_sts_unchk
