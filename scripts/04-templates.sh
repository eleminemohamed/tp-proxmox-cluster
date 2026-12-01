#!/bin/bash
# Étape 4 — Template CT (900) et template VM Alpine (901)
# Script de référence, sur momo1. L'installation d'Alpine se fait à la main dans la console.

# ===== 4.1 Template CT Debian (900) =====
pct create 900 local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst \
  --hostname tpl-debian-ct --cores 1 --memory 512 --swap 512 \
  --rootfs ceph-vm:4 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 --password 'MotDePasse'

pct start 900
pct exec 900 -- bash -c "apt update && apt -y full-upgrade && apt -y install curl vim && apt clean"
pct shutdown 900
pct template 900

# Test : pct clone 900 110 --hostname ct-clone-test --full && pct start 110
# Nettoyage : pct stop 110 && pct destroy 110

# ===== 4.2 Template VM Alpine (901) =====
egrep -c '(vmx|svm)' /proc/cpuinfo   # doit être > 0 (virtualisation imbriquée)

cd /var/lib/vz/template/iso/
wget https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/alpine-virt-3.24.4-x86_64.iso

qm create 901 --name tpl-alpine-vm --ostype l26 \
  --cores 1 --memory 1024 \
  --scsihw virtio-scsi-pci --scsi0 ceph-vm:8 \
  --net0 virtio,bridge=vmbr0 \
  --ide2 local:iso/alpine-virt-3.24.4-x86_64.iso,media=cdrom \
  --boot order='scsi0;ide2' --agent 1
qm start 901

# --- Dans la console de la VM 901 ---
#   setup-alpine   (fr/fr, tpl-alpine, eth0/dhcp, Europe/Paris, mirror c puis f, openssh, sda/sys)
#   reboot
#   apk update && apk add qemu-guest-agent && rc-update add qemu-guest-agent
#   poweroff

# --- Puis sur momo1 ---
# qm set 901 --ide2 none
# qm template 901

# Test : qm clone 901 120 --name vm-clone-test --full && qm start 120
#        qm agent 120 network-get-interfaces | grep '"ip-address"'
# Nettoyage : qm stop 120 && qm destroy 120
