#!/bin/bash
# Étape 3 — Un CT Debian par nœud
# À lancer sur CHAQUE nœud, avec son propre ID :
#   momo1 -> ./03-ct-par-noeud.sh 101 ct-momo1
#   momo2 -> ./03-ct-par-noeud.sh 102 ct-momo2
#   momo3 -> ./03-ct-par-noeud.sh 103 ct-momo3
set -e

VMID="$1"
NAME="$2"
TEMPLATE="debian-13-standard_13.6-1_amd64.tar.zst"

if [ -z "$VMID" ] || [ -z "$NAME" ]; then
  echo "Usage : $0 <VMID> <hostname>"
  exit 1
fi

# Le stockage local n'est pas partagé : chaque nœud télécharge sa copie
pveam update
pveam download local "$TEMPLATE"

read -rsp "Mot de passe root du CT : " PASS; echo

# Disque sur Ceph (obligatoire pour la HA) + nesting (obligatoire pour Debian 13)
pct create "$VMID" "local:vztmpl/$TEMPLATE" \
  --hostname "$NAME" --cores 1 --memory 512 --swap 512 \
  --rootfs ceph-vm:8 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 \
  --password "$PASS" --start 1

pct list
pct exec "$VMID" -- ip -4 a show eth0
