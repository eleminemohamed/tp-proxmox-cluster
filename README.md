# TP Proxmox — Cluster 3 nœuds, Ceph, HA et sauvegardes

**Auteur :** Mohamed Elmin · décembre 2026

Ce guide permet de reconstruire de zéro un cluster **Proxmox VE 9.3** de 3 nœuds, avec stockage **Ceph** partagé, **haute disponibilité** et **sauvegardes automatiques**. Les 3 nœuds sont des VMs hébergées sur un ESXi (10.30.1.4).

| Objectif du TP | Statut |
| --- | --- |
| Cluster de 3 nœuds | ✅ Réalisé |
| Stockage partagé Ceph | ✅ Réalisé |
| Un CT sur chaque nœud | ✅ Réalisé |
| Template CT et template VM | ✅ Réalisé |
| Template cloud-init Debian déployé | ✅ Réalisé |
| Haute disponibilité (répartition + bascule) | ✅ Réalisé |
| Backup automatisé des VMs | ✅ Réalisé (sur CephFS, sans PBS) |
| Réseau isolé VXLAN | ⏸️ Non réalisé ([méthode documentée](#limites-et-améliorations)) |

## Sommaire

- [Architecture](#architecture)
- [Prérequis](#prérequis)
- [Étape 1 — Préparer les nœuds et créer le cluster](#étape-1--préparer-les-nœuds-et-créer-le-cluster)
- [Étape 2 — Stockage partagé Ceph](#étape-2--stockage-partagé-ceph)
- [Étape 3 — Un CT Debian sur chaque nœud](#étape-3--un-ct-debian-sur-chaque-nœud)
- [Étape 4 — Template CT et template VM](#étape-4--template-ct-et-template-vm)
- [Étape 5 — Template cloud-init Debian](#étape-5--template-cloud-init-debian)
- [Étape 6 — Haute disponibilité et test de bascule](#étape-6--haute-disponibilité-et-test-de-bascule)
- [Étape 7 — Sauvegardes automatisées sur CephFS](#étape-7--sauvegardes-automatisées-sur-cephfs)
- [Problèmes rencontrés et solutions](#problèmes-rencontrés-et-solutions)
- [Limites et améliorations](#limites-et-améliorations)
- [Récapitulatif des ressources](#récapitulatif-des-ressources)

**Comment lire ce guide :**

- Tout est fait en ligne de commande, en SSH sur les nœuds (`ssh root@10.30.1.12X`).
- Chaque étape suit le même ordre : objectif, commandes, vérification.
- Chaque bloc de commandes indique **sur quel nœud** le lancer. Une commande lancée sur le mauvais nœud est l'erreur la plus fréquente de ce TP.
- Les étapes se suivent : chacune dépend de la précédente.
- Les commandes de chaque étape sont aussi rangées dans le dossier [`scripts/`](scripts/).

## Architecture

Les 3 nœuds forment un cluster et partagent le même stockage Ceph. Les disques des VM et des CT étant sur Ceph, la HA peut redémarrer n'importe quelle machine sur un autre nœud.

![Architecture du TP](images/architecture.svg)

Chaque nœud porte un moniteur, un manager, un OSD et un serveur de métadonnées Ceph : la perte d'un nœud ne coupe ni le cluster ni le stockage.

## Prérequis

Il faut 3 VMs identiques sur l'ESXi, soit environ 12 vCPU et 24 Go de RAM au total.

### Ressources par VM

| Ressource | Valeur | Rôle |
| --- | --- | --- |
| vCPU | 4 | Virtualisation imbriquée activée (voir plus bas) |
| RAM | 8 Go (6 Go minimum) | Ceph consomme beaucoup de mémoire |
| Disque 1 | 40 Go, thin | Système Proxmox |
| Disque 2 | 50 Go, thin, laissé vide | OSD Ceph |
| Carte réseau | 1 | Réseau 10.30.1.0/24 |
| Lecteur CD | ISO Proxmox VE 9.x | Installation |

### Réglages dans l'ESXi (Modifier les paramètres de chaque VM)

1. **Système d'exploitation invité** : Linux, Debian GNU/Linux 64 bits.
2. **CPU** : cocher « Exposer la virtualisation assistée par matériel au système d'exploitation invité ». Sans cette option, les VMs KVM ne démarrent pas dans Proxmox. Elle ne se modifie que VM éteinte.
3. **Contrôleur SCSI** : VMware Paravirtual ou LSI Logic.
4. **Disques** : provisionnement dynamique (thin). Le 2e disque peut être ajouté VM allumée.
5. **Port group / vSwitch** : passer à « Accepter » le mode promiscuité, les modifications d'adresse MAC et les transmissions forgées. Sans ça, les VMs et CT dans Proxmox n'ont pas de réseau.

### Installation de Proxmox VE

Installer Proxmox sur le **disque 1 uniquement**, sans toucher au disque 2. Valeurs saisies dans l'installateur :

| Nœud | Nom affiché | FQDN | IP | Passerelle | DNS |
| --- | --- | --- | --- | --- | --- |
| 1 | momo1 | pve1.lab.local | 10.30.1.127/24 | 10.30.1.254 | 10.30.1.254 |
| 2 | momo2 | pve2.lab.local | 10.30.1.128/24 | 10.30.1.254 | 10.30.1.254 |
| 3 | momo3 | pve3.lab.local | 10.30.1.129/24 | 10.30.1.254 | 10.30.1.254 |

Le FQDN (Fully Qualified Domain Name) est le nom complet : hostname + domaine. L'installateur exige un domaine ; `lab.local` suffit en lab. Le hostname de chaque nœud doit être unique et ne plus changer après la création du cluster.

**Vérification :** l'interface web répond sur `https://10.30.1.127:8006`, `.128` et `.129`.

## Étape 1 — Préparer les nœuds et créer le cluster

**Objectif :** réunir les 3 nœuds dans un cluster `cluster-tp` avec quorum.

### 1.1 Dépôts no-subscription — sur les 3 nœuds

Sans abonnement, les dépôts enterprise renvoient une erreur 401 à chaque `apt update`. On les désactive et on ajoute le dépôt gratuit.

```bash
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
reboot
```

Le redémarrage est indispensable : il charge le nouveau noyau. Les 3 nœuds doivent finir sur **le même noyau** (`uname -r`), sinon Ceph se comporte différemment selon le nœud (voir [Problèmes rencontrés](#problèmes-rencontrés-et-solutions)).

### 1.2 Résolution des noms — sur les 3 nœuds

Chaque nœud doit résoudre le nom des deux autres.

```bash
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
```

Version de Proxmox, `/etc/hosts` et dépôt no-subscription sur momo1 :

![Version Proxmox, hosts et dépôt](images/version-hosts.png)

### 1.3 Créer le cluster — sur momo1 uniquement

```bash
pvecm create cluster-tp
```

### 1.4 Rejoindre le cluster — sur momo2, puis sur momo3 (un par un)

```bash
pvecm add 10.30.1.127
```

La commande demande le mot de passe root de momo1, puis de confirmer l'empreinte (`yes`). Attendre la fin du premier avant de lancer le second.

### 1.5 Vérification — sur n'importe quel nœud

```bash
pvecm status
```

Résultat obtenu :

```text
Name:             cluster-tp
Nodes:            3
Quorate:          Yes
Expected votes:   3
Total votes:      3
Quorum:           2

    Nodeid      Votes Name
0x00000001          1 10.30.1.127 (local)
0x00000002          1 10.30.1.128
0x00000003          1 10.30.1.129
```

Le quorum est de 2 : le cluster reste fonctionnel si un nœud tombe.

![Cluster cluster-tp avec 3 nœuds](images/cluster.png)

## Étape 2 — Stockage partagé Ceph

**Objectif :** un pool Ceph `ceph-vm` répliqué sur les 3 nœuds, visible par tous. C'est ce stockage partagé qui permet la HA : un disque sur Ceph est accessible depuis n'importe quel nœud.

Version installée : Ceph 20.2.5 « Tentacle ».

### 2.1 Installer Ceph — sur les 3 nœuds

```bash
pveceph install --repository no-subscription
```

Répondre `Y` à la confirmation.

### 2.2 Initialiser la configuration — sur momo1 uniquement

Vérifier d'abord le réseau :

```bash
ip -4 route show dev vmbr0
# 10.30.1.0/24 proto kernel scope link src 10.30.1.127
```

```bash
pveceph init --network 10.30.1.0/24
```

Cette commande écrit `/etc/pve/ceph.conf`, partagé automatiquement avec les 3 nœuds. `--network` fixe le réseau utilisé par les moniteurs, les OSD, les clients et la réplication. Avec une seule carte réseau, un seul réseau suffit.

### 2.3 Moniteurs et managers — sur chaque nœud, momo1 en premier

```bash
pveceph mon create
pveceph mgr create
```

3 moniteurs donnent un quorum Ceph qui survit à la perte d'un nœud. Un manager est actif, les deux autres sont en secours.

### 2.4 OSD sur le 2e disque — sur chaque nœud

```bash
lsblk                       # sdb (50 Go) doit apparaître sans partition
pveceph osd create /dev/sdb
```

Si `sdb` n'apparaît pas après l'ajout du disque dans l'ESXi, forcer la détection sans redémarrer :

```bash
for h in /sys/class/scsi_host/host*/scan; do echo "- - -" > $h; done
```

Si le disque est refusé parce qu'il contient déjà des données : `wipefs -a /dev/sdb`.

### 2.5 Créer le pool partagé — sur momo1 uniquement

```bash
pveceph pool create ceph-vm --add_storages
ceph osd pool set ceph-vm pg_autoscale_mode on
```

Le pool est en **size 3 / min_size 2** : chaque donnée existe en 3 copies, une par nœud, et reste accessible tant que 2 nœuds sont en ligne. L'autoscaler règle le nombre de PGs (placement groups) adapté à 3 OSD.

### 2.6 Vérification — sur n'importe quel nœud

```bash
ceph -s
pvesm status
```

Résultat obtenu :

```text
health: HEALTH_OK
mon: 3 daemons, quorum momo1,momo2,momo3
mgr: momo1(active), standbys: momo2, momo3
osd: 3 osds: 3 up, 3 in
pgs:   33 active+clean
usage: 150 GiB brut

Name      Type   Status
ceph-vm   rbd    active    (environ 50 Go utiles : 150 Go / 3 copies)
```

![Stockage ceph-vm sur momo1](images/ceph-vm.png)

## Étape 3 — Un CT Debian sur chaque nœud

**Objectif :** un conteneur LXC Debian 13 par nœud (101, 102, 103), avec son disque sur Ceph.

### 3.1 Télécharger le template Debian — sur les 3 nœuds

Le stockage `local` n'est pas partagé : chaque nœud télécharge sa copie.

```bash
pveam update
pveam available --section system | grep debian
pveam download local debian-13-standard_13.6-1_amd64.tar.zst
```

Prendre la version **amd64** (arm64 sert aux processeurs ARM).

### 3.2 Créer le CT — chaque commande sur son propre nœud

`pct create` crée le CT sur le nœud où la commande est lancée.

| Nœud | VMID | Hostname |
| --- | --- | --- |
| momo1 | 101 | ct-momo1 |
| momo2 | 102 | ct-momo2 |
| momo3 | 103 | ct-momo3 |

Commande pour momo1 (changer l'ID et le hostname sur les autres nœuds) :

```bash
pct create 101 local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst \
  --hostname ct-momo1 --cores 1 --memory 512 --swap 512 \
  --rootfs ceph-vm:8 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 \
  --password 'MotDePasse' --start 1
```

Points importants :

- `--rootfs ceph-vm:8` place le disque sur Ceph et non sur `local-lvm`. C'est obligatoire pour que la HA puisse déplacer le CT.
- `--features nesting=1` est nécessaire pour Debian 13 : sa version de systemd (257) ne fonctionne pas correctement dans un CT non privilégié sans cette option.

### 3.3 Vérification

```bash
pct list                          # sur chaque nœud
pct exec 101 -- ip -4 a show eth0 # IP obtenue par DHCP
pvesh get /cluster/resources --type vm   # vue de tout le cluster
```

Résultat obtenu : `lxc/101`, `lxc/102` et `lxc/103` en `started`, un par nœud. Le message `/dev/rbd0` pendant la création confirme que le disque est monté depuis Ceph.

## Étape 4 — Template CT et template VM

**Objectif :** un modèle de CT Debian (900) et un modèle de VM Alpine (901), clonables en quelques secondes. Tout se fait sur momo1.

### 4.1 Template CT Debian (ID 900) — sur momo1

```bash
# Créer le CT de base
pct create 900 local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst \
  --hostname tpl-debian-ct --cores 1 --memory 512 --swap 512 \
  --rootfs ceph-vm:4 \
  --net0 name=eth0,bridge=vmbr0,ip=dhcp \
  --unprivileged 1 --features nesting=1 --password 'MotDePasse'

# Le préparer : mise à jour, outils, nettoyage
pct start 900
pct exec 900 -- bash -c "apt update && apt -y full-upgrade && apt -y install curl vim && apt clean"
pct shutdown 900

# Le convertir en template
pct template 900
```

**Vérification par un clone de test :**

```bash
pct clone 900 110 --hostname ct-clone-test --full
pct start 110
pct list
```

Résultat obtenu : le clone part du disque `ceph-vm:base-900-disk-0` (le préfixe `base-` marque un template), environ 630 Mo sont copiés, et `110 ct-clone-test` passe en `running`. Supprimer ensuite le clone : `pct stop 110 && pct destroy 110`.

### 4.2 Template VM Alpine (ID 901) — sur momo1

Alpine est choisi parce que l'image est légère et s'installe en 2 minutes.

**Prérequis : la virtualisation imbriquée.**

```bash
egrep -c '(vmx|svm)' /proc/cpuinfo   # doit être supérieur à 0
```

Si le résultat est 0, activer l'option CPU dans l'ESXi (voir [Prérequis](#prérequis)), un nœud à la fois, en attendant `HEALTH_OK` dans `ceph -s` avant de passer au suivant.

**Télécharger l'ISO :**

```bash
cd /var/lib/vz/template/iso/
wget https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/alpine-virt-3.24.4-x86_64.iso
```

**Créer et démarrer la VM :**

```bash
qm create 901 --name tpl-alpine-vm --ostype l26 \
  --cores 1 --memory 1024 \
  --scsihw virtio-scsi-pci --scsi0 ceph-vm:8 \
  --net0 virtio,bridge=vmbr0 \
  --ide2 local:iso/alpine-virt-3.24.4-x86_64.iso,media=cdrom \
  --boot order='scsi0;ide2' --agent 1
qm start 901
```

**Installer Alpine** dans la console web (momo1 → 901 → Console), connexion `root` sans mot de passe, puis `setup-alpine` :

| Question | Réponse |
| --- | --- |
| Keyboard layout | fr / fr |
| Hostname | tpl-alpine |
| Interface / IP | eth0 / dhcp |
| Root password | au choix |
| Timezone | Europe/Paris |
| Mirror | c (active community), puis f |
| SSH server | openssh |
| Disk / mode | sda / sys, puis y |

Après `reboot`, se reconnecter et installer l'agent invité :

```sh
apk update
apk add qemu-guest-agent
rc-update add qemu-guest-agent
poweroff
```

**Convertir en template — sur momo1 :**

```bash
qm set 901 --ide2 none
qm template 901
```

**Vérification par un clone de test :**

```bash
qm clone 901 120 --name vm-clone-test --full
qm start 120
qm agent 120 network-get-interfaces | grep '"ip-address"'
```

Résultat obtenu : le clone démarre et l'agent remonte l'IP `10.30.1.37`, obtenue par DHCP. Supprimer ensuite le clone : `qm stop 120 && qm destroy 120`.

## Étape 5 — Template cloud-init Debian

**Objectif :** un template (9000) bâti sur l'image cloud officielle de Debian 13. Au premier démarrage, cloud-init configure tout seul l'utilisateur, le mot de passe, la clé SSH, le hostname et le réseau : aucune installation manuelle. Tout se fait sur momo1.

### 5.1 Télécharger l'image cloud Debian 13

```bash
cd /root
wget https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2
```

### 5.2 Créer la VM et importer le disque

```bash
qm create 9000 --name tpl-debian-cloudinit --ostype l26 \
  --cores 1 --memory 1024 \
  --net0 virtio,bridge=vmbr0 \
  --scsihw virtio-scsi-pci --agent 1

qm set 9000 --scsi0 ceph-vm:0,import-from=/root/debian-13-genericcloud-amd64.qcow2
qm disk resize 9000 scsi0 10G
```

### 5.3 Lecteur cloud-init et console série

```bash
qm set 9000 --ide2 ceph-vm:cloudinit
qm set 9000 --boot order=scsi0
qm set 9000 --serial0 socket --vga serial0
```

Les images cloud Debian affichent leur sortie sur le port série : sans `--serial0`, la console reste noire.

### 5.4 Paramètres cloud-init par défaut

```bash
qm set 9000 --ciuser debian --cipassword 'MotDePasse' \
  --sshkeys /root/.ssh/id_rsa.pub \
  --ipconfig0 ip=dhcp
```

`--sshkeys` injecte la clé publique de momo1 : momo1 se connecte ensuite à la VM sans mot de passe.

### 5.5 Convertir en template

```bash
qm template 9000
```

### 5.6 Déployer une VM depuis le template

```bash
qm clone 9000 200 --name vm-cloud-01 --full
qm set 200 --ipconfig0 ip=dhcp
qm start 200
```

### 5.7 Vérification

```bash
qm cloudinit dump 200 user   # configuration générée par Proxmox
qm terminal 200              # console série ; quitter avec Ctrl + O
```

Résultat obtenu avec `qm cloudinit dump` (hash et clé raccourcis) :

```yaml
#cloud-config
hostname: vm-cloud-01
manage_etc_hosts: true
fqdn: vm-cloud-01
user: debian
password: $5$...(hash)
ssh_authorized_keys:
  - ssh-rsa AAAA...== root@momo1
chpasswd:
  expire: False
users:
  - default
package_upgrade: true
```

On y voit que cloud-init reprend le nom de la VM comme hostname, crée l'utilisateur `debian` avec un mot de passe haché et injecte la clé SSH de momo1. `package_upgrade: true` lance un `apt upgrade` au premier démarrage, qui peut donc durer quelques minutes.

Test final depuis momo1, avec l'IP affichée par `ip -4 a` dans la VM : `ssh debian@<IP>` doit ouvrir une session sans demander de mot de passe.

## Étape 6 — Haute disponibilité et test de bascule

**Objectif :** répartir les ressources sur les 3 nœuds et les redémarrer automatiquement ailleurs si un nœud tombe. Les commandes `ha-manager` agissent sur tout le cluster : elles se lancent depuis n'importe quel nœud allumé.

### 6.1 Placement selon la charge — une fois, sur momo1

```bash
nano /etc/pve/datacenter.cfg
```

Ajouter la ligne :

```text
crs: ha=static,ha-rebalance-on-start=1
```

Le gestionnaire HA place alors chaque ressource sur le nœud le moins chargé (CPU et RAM configurés).

### 6.2 Mettre les ressources sous HA

```bash
ha-manager add ct:101 --state started --max_restart 1 --max_relocate 1
ha-manager add ct:102 --state started --max_restart 1 --max_relocate 1
ha-manager add ct:103 --state started --max_restart 1 --max_relocate 1
ha-manager add vm:200 --state started --max_restart 1 --max_relocate 1
```

`max_restart 1` : une tentative de redémarrage sur place. `max_relocate 1` : puis un déplacement vers un autre nœud.

### 6.3 Règles de répartition (Proxmox 9)

```bash
# Anti-affinité : jamais deux de ces CT sur le même nœud
ha-manager rules add resource-affinity repartition-ct \
  --resources ct:101,ct:102,ct:103 --affinity negative

# Affinité de nœud : vm:200 préfère momo1 (priorité 2)
ha-manager rules add node-affinity pref-vm200 \
  --resources vm:200 --nodes momo1:2,momo2:1,momo3:1
```

### 6.4 Vérification

```bash
ha-manager status
ha-manager rules config
```

Résultat attendu : `quorum OK`, un `master`, `fencing armed`, 3 `lrm` actifs avec leur watchdog, chaque service en `started` et les 2 règles `in use`.

![Configuration HA et règles](images/ha.png)

### 6.5 Test de bascule

Le test simule la panne brutale de momo1, qui porte ct:101 et vm:200.

1. Sur **momo2**, surveiller la HA : `watch -n 5 ha-manager status`.
2. Dans l'ESXi, couper momo1 avec **Mise sous tension → Mettre hors tension** (pas « Arrêter l'invité » : on veut une panne, pas un arrêt propre).
3. Observer pendant 3 à 4 minutes, sans rien toucher.
4. Sur momo2, retirer la règle d'anti-affinité : `ha-manager rules remove repartition-ct`.
5. Rallumer momo1 dans l'ESXi, puis remettre la règle (commande du 6.3).

| Moment | ct:101 | vm:200 | Explication |
| --- | --- | --- | --- |
| Avant la panne | momo1, started | momo1, started | État nominal |
| Pendant, règle active | reste arrêté | redémarre sur momo2 ou momo3 | momo1 est isolé (fence), mais ct:101 ne peut aller nulle part : momo2 et momo3 ont déjà chacun un CT |
| Pendant, règle retirée | redémarre sur momo3 | sur momo2 ou momo3 | Plus de contrainte : la HA déplace ct:101 |
| Après retour de momo1 et remise de la règle | relocate de momo3 vers momo1 | revient sur momo1 | La règle et la préférence de nœud ramènent chaque ressource chez elle |

Les captures n'ont pas été prises pendant la panne. Les états « avant » et « après » ont été relevés ; l'état `ct:101 (momo3, relocate)` après le retour de momo1 prouve que ct:101 avait bien basculé sur momo3.

État final relevé après le test :

```text
quorum OK
master momo2 (active) - static load CRS
fencing armed (CRM watchdog active)
lrm momo1 (active, watchdog active)
lrm momo2 (active, watchdog active)
lrm momo3 (active, watchdog active)
service ct:101 (momo1, started)
service ct:102 (momo2, started)
service ct:103 (momo3, started)
service vm:200 (momo1, started)
```

**À retenir :** une anti-affinité stricte avec autant de ressources que de nœuds bloque la bascule. C'est un choix : on privilégie la répartition au détriment de la disponibilité. Pour avoir les deux, il faudrait un 4e nœud ou une règle portant sur 2 CT seulement.

## Étape 7 — Sauvegardes automatisées sur CephFS

**Objectif :** sauvegarder toutes les VMs et tous les CT chaque nuit, sur un stockage visible par les 3 nœuds. Un stockage local à un seul nœud ne convient pas : le job échouerait sur les deux autres. On crée donc un CephFS, un système de fichiers partagé basé sur le Ceph existant, sans disque supplémentaire.

| Étape | Où |
| --- | --- |
| 7.1 Serveurs de métadonnées (MDS) | Les 3 nœuds |
| 7.2 Création du CephFS | Un seul nœud (momo1) |
| 7.3 Backup manuel | Le nœud où tourne la VM |
| 7.4 Job automatique | Un seul nœud : `/etc/pve/jobs.cfg` est partagé |
| 7.5 Vérification | N'importe quel nœud |

### 7.1 Serveurs de métadonnées — sur les 3 nœuds

```bash
pveceph mds create
```

### 7.2 Créer le CephFS — sur momo1

```bash
pveceph fs create --name cephfs --add-storage
pvesm set cephfs --content backup,iso,vztmpl
pvesm status    # cephfs doit être active
```

### 7.3 Backup manuel — sur le nœud qui porte la VM

`vzdump` ne sauvegarde que les VMs présentes sur le nœud où il est lancé. Lancé sur un autre nœud, il se termine **sans erreur et sans rien sauvegarder**.

```bash
ha-manager status | grep vm:200      # vm:200 (momo1, started)
vzdump 200 --storage cephfs --mode snapshot --compress zstd
pvesm list cephfs --content backup
```

Résultat obtenu :

```text
INFO: include disk 'scsi0' 'ceph-vm:vm-200-disk-0' 10G
INFO: creating vzdump archive '/mnt/pve/cephfs/dump/vzdump-qemu-200-2026_12_01-10_00_43.vma.zst'
INFO: backup is sparse: 8.77 GiB (87%) total zero data
INFO: archive file size: 403MB
INFO: Backup job finished successfully

cephfs:backup/vzdump-qemu-200-2026_12_01-10_00_43.vma.zst  vma.zst  backup  423310085  200
```

Le disque de 10 Go donne une archive de 403 Mo grâce à la compression zstd et aux 87 % de blocs vides. Le mode `snapshot` sauvegarde la VM sans l'arrêter.

### 7.4 Job automatique — sur momo1

```bash
pvesh create /cluster/backup --id backup-quotidien \
  --schedule '02:00' --storage cephfs --all 1 \
  --mode snapshot --compress zstd \
  --prune-backups keep-daily=7,keep-weekly=4 --enabled 1
```

| Paramètre | Effet |
| --- | --- |
| `--schedule '02:00'` | Tous les jours à 2 h |
| `--all 1` | Toutes les VMs et tous les CT du cluster ; chaque nœud sauvegarde ce qui tourne chez lui |
| `--mode snapshot` | Sans arrêt des machines |
| `--prune-backups keep-daily=7,keep-weekly=4` | Garde 7 sauvegardes quotidiennes et 4 hebdomadaires, supprime les plus anciennes |

### 7.5 Vérification — sur n'importe quel nœud

```bash
cat /etc/pve/jobs.cfg
ceph fs status
```

Résultat obtenu :

```text
vzdump: backup-quotidien
        schedule 02:00
        all 1
        compress zstd
        enabled 1
        mode snapshot
        prune-backups keep-daily=7,keep-weekly=4
        storage cephfs

cephfs - 3 clients
RANK  STATE    MDS
 0    active  momo1
STANDBY MDS
   momo3
   momo2
```

Un MDS est actif et deux sont en secours : CephFS, et donc les sauvegardes, restent accessibles si un nœud tombe.

**Remarque :** le message `agent configured but not running` pendant le backup vient de l'image cloud Debian, livrée sans agent QEMU. La sauvegarde fonctionne, mais sans figer le système de fichiers. Correction dans la VM : `sudo apt install qemu-guest-agent`.

## Problèmes rencontrés et solutions

Sept problèmes sont apparus pendant le déploiement. Tous sont reproductibles et ont une correction simple.

| Symptôme | Cause | Solution |
| --- | --- | --- |
| `lsblk` ne montre que `sda` : pas de disque pour l'OSD | Le 2e disque n'avait pas été ajouté aux VMs dans l'ESXi | Ajouter un disque de 50 Go thin dans l'ESXi, puis relancer le scan SCSI (étape 2.4) |
| `HEALTH_WARN: 1 pools have too many placement groups` | Pool créé avec 128 PGs, trop pour 3 OSD | `ceph osd pool set ceph-vm pg_autoscale_mode on` ; retour à `HEALTH_OK` avec 33 PGs |
| `WARN: Systemd 257 detected. You may need to enable nesting.` | Debian 13 a besoin du nesting dans un CT non privilégié | `pct set 101 --features nesting=1 && pct reboot 101` ; pour les CT suivants, `--features nesting=1` dès la création |
| `rbd: failed to add secret 'client.admin' to kernel` à la création du CT 103 | Sur momo3 : `/etc/ceph/ceph.client.admin.keyring` absent et noyau non mis à jour (6.17 contre 7.0 sur momo1), avec un crash de `pverados` | Copier la clé depuis `/etc/pve/priv/`, puis `apt full-upgrade` et `reboot` sur momo3. Toujours vérifier `uname -r` sur les 3 nœuds |
| `egrep -c '(vmx\|svm)' /proc/cpuinfo` renvoie 0 | Virtualisation imbriquée non exposée par l'ESXi : les VMs KVM ne démarrent pas | Option CPU « Exposer la virtualisation assistée par matériel », VM éteinte, un nœud à la fois en attendant `HEALTH_OK` |
| `vzdump 200` se termine sans rien produire | Lancé sur momo3 alors que la VM 200 tourne sur momo1 | Lancer `vzdump` sur le nœud qui porte la VM (`ha-manager status`) |
| ct:101 ne bascule pas pendant la panne de momo1 | Règle d'anti-affinité stricte avec 3 CT pour 3 nœuds | Comportement normal de la règle ; voir l'étape 6.5 |

Correction de la clé Ceph manquante, sur le nœud concerné :

```bash
cp /etc/pve/priv/ceph.client.admin.keyring /etc/ceph/ceph.client.admin.keyring
chown ceph:ceph /etc/ceph/ceph.client.admin.keyring
chmod 600 /etc/ceph/ceph.client.admin.keyring
```

Pendant le redémarrage des nœuds pour la virtualisation imbriquée, le manager Ceph actif est passé de momo1 à momo3 sans intervention : c'est une bascule automatique qui confirme la tolérance de panne de Ceph.

## Limites et améliorations

Le VXLAN n'a pas été déployé ; la méthode prévue est décrite ci-dessous pour pouvoir le réaliser plus tard.

### VXLAN (non réalisé) — méthode prévue

Le VXLAN crée un réseau virtuel isolé dont le trafic est encapsulé en UDP 4789 entre les nœuds. Des VMs sur des nœuds différents se retrouvent dans le même LAN privé, séparé du réseau 10.30.1.0/24. Il se configure avec le SDN de Proxmox, une seule fois, sur momo1 :

```bash
pvesh create /cluster/sdn/zones --zone vxzone --type vxlan \
  --peers 10.30.1.127,10.30.1.128,10.30.1.129 --mtu 1450
pvesh create /cluster/sdn/vnets --vnet vxnet1 --zone vxzone --tag 100000
pvesh create /cluster/sdn/vnets/vxnet1/subnets --subnet 192.168.100.0/24 --type subnet
pvesh set /cluster/sdn
```

Test prévu : deux VMs clonées depuis le template 9000, sur deux nœuds différents, branchées sur `vxnet1` en 192.168.100.11 et .12. Le ping entre elles doit répondre ; le ping vers 10.30.1.127 ne doit pas répondre (isolation). La MTU de 1450 compense les 50 octets d'en-tête VXLAN.

### Limites de l'infrastructure actuelle

- **Sauvegardes sur le même Ceph que les VMs.** Si Ceph tombe, les sauvegardes sont perdues avec les données. Amélioration : un Proxmox Backup Server sur une machine séparée (déduplication, vérification, restauration fichier par fichier).
- **Un seul réseau pour tout.** Le trafic du cluster, de Ceph et des VMs passe par la même carte. Amélioration : un réseau dédié à la réplication Ceph (`--cluster-network`) et un lien Corosync redondant.
- **Anti-affinité stricte sur 3 nœuds.** Elle empêche la bascule des CT (étape 6.5). Amélioration : un 4e nœud, ou une règle limitée à 2 CT.
- **Lab imbriqué dans un ESXi.** Les 3 nœuds dépendent d'un seul hôte physique : une panne de l'ESXi arrête tout le cluster. Acceptable en TP, pas en production.
- **Agent QEMU absent de l'image cloud.** À ajouter au template 9000 pour des sauvegardes cohérentes et la remontée d'IP.
- **Noms incohérents.** Les nœuds s'appellent momo1 à momo3 mais leur FQDN est pve1 à pve3.lab.local. Cela fonctionne, mais il vaut mieux les aligner (`momo1.lab.local`) dès l'installation.

## Récapitulatif des ressources

| ID | Nom | Type | Nœud | Stockage | HA |
| --- | --- | --- | --- | --- | --- |
| 101 | ct-momo1 | CT Debian 13 | momo1 | ceph-vm | Oui |
| 102 | ct-momo2 | CT Debian 13 | momo2 | ceph-vm | Oui |
| 103 | ct-momo3 | CT Debian 13 | momo3 | ceph-vm | Oui |
| 200 | vm-cloud-01 | VM Debian 13 (cloud-init) | momo1 | ceph-vm | Oui |
| 900 | tpl-debian-ct | Template CT Debian 13 | momo1 | ceph-vm | Non |
| 901 | tpl-alpine-vm | Template VM Alpine 3.24.4 | momo1 | ceph-vm | Non |
| 9000 | tpl-debian-cloudinit | Template VM cloud-init Debian 13 | momo1 | ceph-vm | Non |

| Élément | Valeur |
| --- | --- |
| Hyperviseur hôte | VMware ESXi 10.30.1.4 |
| Proxmox VE | 9.3.1, noyau 7.0.14-31-pve |
| Ceph | 20.2.5 Tentacle |
| Cluster | cluster-tp, 3 nœuds, quorum 2 |
| Réseau | 10.30.1.0/24, passerelle et DNS 10.30.1.254 |
| Stockages partagés | ceph-vm (RBD, disques), cephfs (sauvegardes, ISO, templates) |
| Sauvegarde | backup-quotidien, 02:00, 7 jours + 4 semaines |

![Ressources du cluster et état HA](images/ressources.png)
