#!/usr/bin/env bash
# Démarre les deux VM. La sauvegarde et la surveillance d'abord.
. "$(dirname "$0")/commun.sh"
CARTE=$(VBoxManage showvminfo "$VM_NAS" --machinereadable | sed -n 's/^hostonlyadapter2="\(.*\)"/\1/p')
VBoxManage hostonlyif ipconfig "$CARTE" --ip 192.168.56.1 --netmask 255.255.255.0
for v in "$VM_SAUV" "$VM_NAS"; do VBoxManage list runningvms | grep -q "\"$v\"" || VBoxManage startvm "$v" --type headless; done
attendre_vm
