#!/bin/bash
# Étape 2 — Stockage partagé Ceph
# Script de référence : à lancer bloc par bloc, sur le nœud indiqué.

# --- Sur les 3 nœuds ---
pveceph install --repository no-subscription

# --- Sur momo1 uniquement ---
ip -4 route show dev vmbr0          # doit afficher 10.30.1.0/24
pveceph init --network 10.30.1.0/24

# --- Sur chaque nœud, momo1 en premier ---
pveceph mon create
pveceph mgr create

# --- Sur chaque nœud : OSD sur le 2e disque ---
# Si sdb n'apparaît pas après l'ajout dans l'ESXi :
#   for h in /sys/class/scsi_host/host*/scan; do echo "- - -" > $h; done
lsblk
pveceph osd create /dev/sdb

# --- Sur momo1 uniquement : pool partagé ---
pveceph pool create ceph-vm --add_storages
ceph osd pool set ceph-vm pg_autoscale_mode on

# --- Vérification (n'importe quel nœud) ---
ceph -s          # HEALTH_OK, 3 mons, 3 osds up/in
pvesm status     # ceph-vm active

# --- Si un nœud renvoie "rbd: failed to add secret 'client.admin'" ---
# cp /etc/pve/priv/ceph.client.admin.keyring /etc/ceph/ceph.client.admin.keyring
# chown ceph:ceph /etc/ceph/ceph.client.admin.keyring
# chmod 600 /etc/ceph/ceph.client.admin.keyring
