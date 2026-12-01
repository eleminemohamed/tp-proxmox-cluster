#!/bin/bash
# Étape 1 — Préparer les nœuds et créer le cluster
# Script de référence : à lancer bloc par bloc, sur le nœud indiqué.

# --- Sur les 3 nœuds : dépôts no-subscription + mise à jour ---
echo "Enabled: no" >> /etc/apt/sources.list.d/pve-enterprise.sources
echo "Enabled: no" >> /etc/apt/sources.list.d/ceph.sources

cat > /etc/apt/sources.list.d/proxmox.sources <<'EOF'
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
EOF

apt update && apt full-upgrade -y
# reboot   # indispensable : les 3 nœuds doivent avoir le même noyau (uname -r)

# --- Sur les 3 nœuds : résolution des noms ---
cat > /etc/hosts <<'EOF'
127.0.0.1 localhost.localdomain localhost
10.30.1.127 pve1.lab.local momo1
10.30.1.128 pve2.lab.local momo2
10.30.1.129 pve3.lab.local momo3

::1     ip6-localhost ip6-loopback
fe00::0 ip6-localnet
ff00::0 ip6-mcastprefix
ff02::1 ip6-allnodes
ff02::2 ip6-allrouters
EOF
ping -c 2 momo1 && ping -c 2 momo2 && ping -c 2 momo3

# --- Sur momo1 uniquement ---
# pvecm create cluster-tp

# --- Sur momo2, puis sur momo3 (un par un) ---
# pvecm add 10.30.1.127

# --- Vérification (n'importe quel nœud) ---
# pvecm status   # Nodes: 3, Quorate: Yes
