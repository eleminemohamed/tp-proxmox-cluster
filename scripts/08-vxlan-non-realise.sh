#!/bin/bash
# Étape 8 — Réseau isolé VXLAN (NON RÉALISÉ pendant le TP, méthode prévue)
# Une seule fois, sur momo1.

pvesh create /cluster/sdn/zones --zone vxzone --type vxlan \
  --peers 10.30.1.127,10.30.1.128,10.30.1.129 --mtu 1450
pvesh create /cluster/sdn/vnets --vnet vxnet1 --zone vxzone --tag 100000
pvesh create /cluster/sdn/vnets/vxnet1/subnets --subnet 192.168.100.0/24 --type subnet
pvesh set /cluster/sdn

# Vérification sur chaque nœud : ip -d link show vxnet1

# Test : deux VMs depuis le template 9000 sur deux nœuds différents
# Sur momo1 :
#   qm clone 9000 201 --name vx-vm1 --full
#   qm set 201 --net0 virtio,bridge=vxnet1 --ipconfig0 ip=192.168.100.11/24
#   qm start 201
#   qm clone 9000 202 --name vx-vm2 --full --target momo2
# Sur momo2 :
#   qm set 202 --net0 virtio,bridge=vxnet1 --ipconfig0 ip=192.168.100.12/24
#   qm start 202
# Dans vx-vm1 : ping 192.168.100.12 (doit répondre), ping 10.30.1.127 (ne doit pas répondre)
