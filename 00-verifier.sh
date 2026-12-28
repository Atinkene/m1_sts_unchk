#!/usr/bin/env bash
# Vérifie que le PC hôte peut accueillir la maquette. Ne modifie rien.
. "$(dirname "$0")/commun.sh"
pb=0
titre "Virtualisation"
if grep -qE 'svm|vmx' /proc/cpuinfo; then ok "processeur compatible"; else echo "Activez SVM (AMD) ou VT-x (Intel) dans le BIOS"; pb=1; fi
if [ -e /dev/vboxdrv ]; then ok "module VirtualBox chargé"; else echo "Module VirtualBox absent : sudo modprobe vboxdrv (si refus « Key was rejected », c'est Secure Boot)"; pb=1; fi
if grep -q '^kvm_' /proc/modules; then echo "KVM est chargé et peut bloquer VirtualBox : sudo modprobe -r kvm_amd kvm_intel kvm"; pb=1; fi
v=$(VBoxManage --version 2>/dev/null | tail -n 1 || true)
case "$v" in [0-6].*) echo "VirtualBox $v plante avec les noyaux récents (VERR_VMM_SET_JMP_ABORTED_RESUME) : installez la version 7.1 d'Oracle"; pb=1;; esac
titre "Commandes nécessaires"
for c in VBoxManage qemu-img cloud-localds smbclient ssh-keygen openssl; do
  if command -v "$c" >/dev/null; then ok "$c"; else echo "manquante : $c"; pb=1; fi
done
titre "Mémoire et disque"
libre=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
echo "Mémoire disponible : $libre Mo (il en faut environ $((2*RAM_MO + 300)))"
[ "$libre" -ge $((2*RAM_MO + 300)) ] || { echo "Fermez le navigateur et les applications lourdes avant de continuer."; pb=1; }
df -h "$HOME"
titre "Résultat"
if [ $pb = 0 ]; then ok "Prêt : lancez ./01-creer-vms.sh"
else echo "Corrigez les points ci-dessus. Paquets : sudo apt install -y virtualbox qemu-utils cloud-image-utils smbclient"; exit 1; fi
