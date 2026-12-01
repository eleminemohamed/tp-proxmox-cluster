#!/bin/bash
# Étape 6 — Haute disponibilité
# Les commandes ha-manager agissent sur tout le cluster : n'importe quel nœud allumé.

# --- Une fois : placement selon la charge ---
grep -q '^crs:' /etc/pve/datacenter.cfg || \
  echo 'crs: ha=static,ha-rebalance-on-start=1' >> /etc/pve/datacenter.cfg

# --- Ressources sous HA ---
for res in ct:101 ct:102 ct:103 vm:200; do
  ha-manager add "$res" --state started --max_restart 1 --max_relocate 1
done

# --- Règles (Proxmox 9) ---
# Anti-affinité : jamais deux de ces CT sur le même nœud
ha-manager rules add resource-affinity repartition-ct \
  --resources ct:101,ct:102,ct:103 --affinity negative

# Affinité de nœud : vm:200 préfère momo1
ha-manager rules add node-affinity pref-vm200 \
  --resources vm:200 --nodes momo1:2,momo2:1,momo3:1

# --- Vérification ---
ha-manager status
ha-manager rules config

# --- Test de bascule (voir README, étape 6.5) ---
# Sur momo2 : watch -n 5 ha-manager status
# ESXi : momo1 -> Mise sous tension -> Mettre hors tension
# Puis : ha-manager rules remove repartition-ct   (pour laisser ct:101 basculer)
