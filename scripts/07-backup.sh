#!/bin/bash
# Étape 7 — Sauvegardes automatisées sur CephFS
# Script de référence : à lancer bloc par bloc, sur le nœud indiqué.

# --- Sur les 3 nœuds : serveurs de métadonnées ---
pveceph mds create

# --- Sur momo1 : CephFS + stockage ---
pveceph fs create --name cephfs --add-storage
pvesm set cephfs --content backup,iso,vztmpl
pvesm status

# --- Backup manuel : sur le nœud qui porte la VM ! ---
# Lancé ailleurs, vzdump se termine sans erreur et sans rien sauvegarder.
ha-manager status | grep vm:200
# vzdump 200 --storage cephfs --mode snapshot --compress zstd
# pvesm list cephfs --content backup

# --- Job automatique : une fois, n'importe quel nœud (jobs.cfg est partagé) ---
pvesh create /cluster/backup --id backup-quotidien \
  --schedule '02:00' --storage cephfs --all 1 \
  --mode snapshot --compress zstd \
  --prune-backups keep-daily=7,keep-weekly=4 --enabled 1

# --- Vérification ---
cat /etc/pve/jobs.cfg
ceph fs status   # 1 MDS active, 2 standby
