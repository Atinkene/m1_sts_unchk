#!/usr/bin/env bash
# Crée les réseaux et les deux machines VirtualBox. Ne demande pas les droits root.
. "$(dirname "$0")/commun.sh"

titre "Clé SSH d'administration"
cle_ssh; ok "$CLE_SSH"

titre "Image Ubuntu Server 24.04"
mkdir -p "$(dirname "$IMAGE_LOCALE")"
[ -s "$IMAGE_LOCALE" ] || wget -c -O "$IMAGE_LOCALE" "$IMAGE_URL"
qemu-img info "$IMAGE_LOCALE" | grep -q 'file format: qcow2' || erreur "image invalide, supprimez-la et relancez"
ok "image prête"

titre "Réseau des clients (192.168.56.0/24)"
# VirtualBox n'autorise par défaut que la plage 192.168.56.0/21 pour ce type de réseau.
CARTE=$(VBoxManage list hostonlyifs | awk '/^Name:/{n=$2} /^IPAddress:/{if ($2=="192.168.56.1") {print n; exit}}')
if [ -z "$CARTE" ]; then
  CARTE=$(VBoxManage hostonlyif create 2>/dev/null | grep -o 'vboxnet[0-9]*' | head -1)
  [ -n "$CARTE" ] || erreur "création de la carte hôte impossible (module vboxnetadp : sudo modprobe vboxnetadp)"
fi
# VirtualBox peut oublier l'adresse après un redémarrage du PC : on la repose à chaque fois.
VBoxManage hostonlyif ipconfig "$CARTE" --ip 192.168.56.1 --netmask 255.255.255.0
ok "$CARTE porte 192.168.56.1 ; le réseau privé des serveurs s'appelle sts-prive"

creer_vm() { # nom, adresse clients, adresse privée, numéro, tailles des disques en Mo...
  local nom=$1 ip=$2 ipp=$3 num=$4; shift 4
  titre "VM $nom"
  if VBoxManage showvminfo "$nom" >/dev/null 2>&1; then
    echo "existe déjà"
  else
    local d="$DOSSIER_VM/$nom" port=2 t
    VBoxManage createvm --name "$nom" --basefolder "$DOSSIER_VM" --ostype Ubuntu_64 --register >/dev/null
    VBoxManage modifyvm "$nom" --memory "$RAM_MO" --cpus 1 --ioapic on --rtcuseutc on --vram 16 \
      --graphicscontroller vmsvga --boot1 disk --boot2 none --boot3 none --boot4 none \
      --uart1 0x3F8 4 --uartmode1 file "$d/console.log" \
      --nic1 nat --nictype1 virtio --macaddress1 "$(mac 0 "$num" | tr -d :)" \
      --nic2 hostonly --hostonlyadapter2 "$CARTE" --nictype2 virtio --macaddress2 "$(mac 1 "$num" | tr -d :)" \
      --nic3 intnet --intnet3 sts-prive --nictype3 virtio --macaddress3 "$(mac 2 "$num" | tr -d :)"
    VBoxManage storagectl "$nom" --name SATA --add sata --controller IntelAhci --portcount 8 --hostiocache on
    echo "conversion du disque système..."
    qemu-img convert -O vdi "$IMAGE_LOCALE" "$d/systeme.vdi"
    VBoxManage modifymedium disk "$d/systeme.vdi" --resize 20480 >/dev/null 2>&1
    VBoxManage storageattach "$nom" --storagectl SATA --port 0 --device 0 --type hdd --medium "$d/systeme.vdi"
    graine "$nom" "$ip" "$ipp" "$num" "$d/graine.iso"
    VBoxManage storageattach "$nom" --storagectl SATA --port 1 --device 0 --type dvddrive --medium "$d/graine.iso"
    for t in "$@"; do
      VBoxManage createmedium disk --filename "$d/donnees$((port-1)).vdi" --size "$t" >/dev/null 2>&1
      VBoxManage storageattach "$nom" --storagectl SATA --port $port --device 0 --type hdd --medium "$d/donnees$((port-1)).vdi"
      port=$((port+1))
    done
  fi
  if VBoxManage list runningvms | grep -q "\"$nom\""; then ok "déjà démarrée"
  else VBoxManage startvm "$nom" --type headless; fi
}
creer_vm "$VM_NAS"  "$IP_NAS"  10.10.50.10 10 10240 10240 10240
creer_vm "$VM_SAUV" "$IP_SAUV" 10.10.50.20 20 30720

titre "Attente du démarrage (quelques minutes la première fois)"
attendre_vm
echo; ok "VM prêtes : lancez ./02-deployer.sh"
