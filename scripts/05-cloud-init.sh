#!/bin/bash
# Étape 5 — Template cloud-init Debian (9000) et déploiement d'une VM (200)
# Sur momo1.
set -e

read -rsp "Mot de passe de l'utilisateur debian : " PASS; echo

cd /root
wget -N https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2

qm create 9000 --name tpl-debian-cloudinit --ostype l26 \
  --cores 1 --memory 1024 \
  --net0 virtio,bridge=vmbr0 \
  --scsihw virtio-scsi-pci --agent 1

qm set 9000 --scsi0 ceph-vm:0,import-from=/root/debian-13-genericcloud-amd64.qcow2
qm disk resize 9000 scsi0 10G

qm set 9000 --ide2 ceph-vm:cloudinit
qm set 9000 --boot order=scsi0
qm set 9000 --serial0 socket --vga serial0   # les images cloud Debian sortent sur le port série

qm set 9000 --ciuser debian --cipassword "$PASS" \
  --sshkeys /root/.ssh/id_rsa.pub \
  --ipconfig0 ip=dhcp

qm template 9000

# Déploiement
qm clone 9000 200 --name vm-cloud-01 --full
qm set 200 --ipconfig0 ip=dhcp
qm start 200

qm cloudinit dump 200 user
echo "Console : qm terminal 200 (quitter avec Ctrl + O)"
