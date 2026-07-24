# Cluster Kubernetes sur Proxmox avec Ansible et kubeadm

![Ansible](https://img.shields.io/badge/Ansible-EE0000?logo=ansible&logoColor=white)
![Kubernetes](https://img.shields.io/badge/Kubernetes-326CE5?logo=kubernetes&logoColor=white)
![Proxmox](https://img.shields.io/badge/Proxmox-E57000?logo=proxmox&logoColor=white)
![Calico](https://img.shields.io/badge/Calico-F26C23)
![Debian](https://img.shields.io/badge/Debian-A81D33?logo=debian&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Automatisation du déploiement d'un cluster **Kubernetes** sur **Proxmox VE** avec **Ansible**, **kubeadm**, **containerd** et **Calico**.

Les VM sont découvertes automatiquement depuis l'API Proxmox grâce à leurs tags. Aucune liste d'adresses IP n'est maintenue dans le dépôt.

---

## Le problème

Déployer Kubernetes manuellement avec kubeadm demande de reproduire la même configuration sur chaque nœud :

- désactiver le swap ;
- charger les modules kernel ;
- configurer les paramètres `sysctl` ;
- installer et configurer containerd ;
- installer kubelet, kubeadm et kubectl ;
- initialiser le control-plane ;
- installer le CNI ;
- générer la commande de jointure ;
- joindre chaque worker.

Les VM évoluent également : un worker est ajouté, recréé ou change d'adresse.

Avec un inventaire Ansible statique, il faut maintenir manuellement la liste des machines en plus de la configuration Kubernetes.

---

## L'approche retenue

**Proxmox est la source de vérité.**

L'inventaire dynamique interroge directement l'API Proxmox et sélectionne les VM à partir de leurs tags.

QEMU Guest Agent fournit leurs informations réseau.

Les rôles Kubernetes sont dérivés des tags :

```text
k8s-master  → tag_k8s_master
k8s-worker  → tag_k8s_worker
```

Ajouter un worker ne nécessite donc pas d'ajouter manuellement son adresse IP au dépôt.

---

## Architecture

```text
                         Proxmox VE
                             |
                             | API
                             v
                inventory/inventory.proxmox.yml
                             |
                    Inventaire dynamique
                             |
             +---------------+---------------+
             |               |               |
             v               v               v
        tag_k8s       tag_k8s_master   tag_k8s_worker
             |               |               |
             |               |               +----> kubeadm join
             |               |
             |               +--------------------> kubeadm init
             |                                      Calico
             |                                      kubeconfig
             |
             +------------------------------------> préparation Linux
                                                    containerd
                                                    kubelet
                                                    kubeadm
                                                    kubectl
```

---

## Inventaire dynamique

L'inventaire est défini dans :

```text
inventory/inventory.proxmox.yml
```

Extrait :

```yaml
filters:
  - proxmox_status == "running"
  - "'ansible' in proxmox_tags_parsed"
  - "'k8s' in proxmox_tags_parsed"

compose:
  ansible_host: proxmox_agent_interfaces[1]["ip-addresses"][0].split('/')[0]

keyed_groups:
  - key: proxmox_tags_parsed
    prefix: tag
```

L'inventaire conserve les VM démarrées portant les tags attendus, récupère leur adresse depuis QEMU Guest Agent et construit automatiquement les groupes Ansible.

---

## Ce que fait le playbook

`site.yml` enchaîne six étapes.

### 1. Préparation des nœuds

Sur `tag_k8s` :

- configuration du hostname ;
- configuration de `/etc/hosts` ;
- installation des paquets système ;
- activation de QEMU Guest Agent ;
- désactivation du swap ;
- chargement persistant de `overlay` et `br_netfilter` ;
- configuration des paramètres `sysctl` nécessaires à Kubernetes.

---

### 2. containerd

Sur `tag_k8s` :

- installation de containerd ;
- génération de sa configuration ;
- activation du service ;
- configuration de `crictl` ;
- activation de `SystemdCgroup`.

<details>
<summary><b>Configuration des cgroups</b></summary>

Le projet configure :

```text
SystemdCgroup = true
```

afin d'aligner containerd avec le gestionnaire de cgroups utilisé par kubelet et le système.

Le socket configuré pour `crictl` est :

```text
/run/containerd/containerd.sock
```

</details>

---

### 3. Composants Kubernetes

Installation de :

```text
kubelet
kubeadm
kubectl
```

Les paquets sont gelés par `dpkg_selections` pour qu'une mise à jour APT ne fasse pas dériver le cluster.

---

### 4. Initialisation du control-plane et Calico

Sur `tag_k8s_master`, le playbook exécute :

```text
kubeadm init
```

avec les CIDR configurés pour les Pods et les Services.

Il installe ensuite le kubeconfig pour l'utilisateur prévu, attend que l'API Kubernetes réponde et déploie Calico.

<details>
<summary><b>Alignement du réseau Calico</b></summary>

Calico est installé via les CRD, l'opérateur Tigera et ses ressources personnalisées.

Le CIDR déclaré dans les ressources Calico est aligné sur :

```text
kubernetes_pod_cidr
```

utilisé par `kubeadm init`.

Le réseau déclaré à Kubernetes et celui utilisé par Calico restent ainsi cohérents.

</details>

---

### 5. Jointure des workers

Le control-plane génère :

```text
kubeadm join
```

puis la commande est exécutée sur les machines `tag_k8s_worker`.

Les tâches qui manipulent cette commande utilisent :

```yaml
no_log: true
```

afin que le token de jointure n'apparaisse pas dans les sorties Ansible.

---

### 6. Vérification

Le playbook termine par :

```bash
kubectl get nodes -o wide
kubectl get pods -A
```

---

## Réentrance

Le playbook est réentrant.

`kubeadm init` ne s'exécute que lorsque :

```text
/etc/kubernetes/admin.conf
```

est absent.

Un worker rejoint le cluster uniquement lorsque :

```text
/etc/kubernetes/kubelet.conf
```

est absent.

Relancer `make run` ne réinitialise donc pas un cluster déjà configuré.

---

## Stack technique

| Technologie | Rôle |
|---|---|
| **Proxmox VE** | hébergement des VM |
| **QEMU Guest Agent** | remontée des informations réseau |
| **Ansible** | configuration et orchestration |
| **kubeadm** | initialisation et jointure du cluster |
| **kubelet** | agent Kubernetes sur chaque nœud |
| **kubectl** | administration du cluster |
| **containerd** | runtime de conteneurs |
| **Calico** | réseau CNI et NetworkPolicy |
| **Makefile** | interface simplifiée pour Ansible |

---

## Structure

```text
kubernetes-kubeadm-ansible/
├── .gitignore
├── LICENSE
├── Makefile
├── README.md
├── ansible.cfg
├── site.yml
│
├── group_vars/
│   └── all/
│       ├── kubernetes.yml
│       ├── local.yml
│       └── local.yml.example
│
└── inventory/
    ├── inventory.proxmox.yml
    ├── proxmox.env
    └── proxmox.env.example
```

Les fichiers suivants restent locaux :

```text
group_vars/all/local.yml
inventory/proxmox.env
```

Le dépôt contient uniquement leurs modèles publics.

---

## Prérequis

### Machine de contrôle

- Ansible ;
- Python ;
- accès SSH par clé ;
- accès à l'API Proxmox ;
- token API Proxmox ;
- collection `community.proxmox`.

Installation :

```bash
ansible-galaxy collection install community.proxmox
```

### VM Kubernetes

- Debian ou distribution dérivée utilisant APT ;
- Python ;
- accès SSH ;
- droits `sudo` ;
- QEMU Guest Agent actif ;
- connectivité réseau entre les nœuds.

Le playbook utilise APT et `dpkg_selections` pour installer et geler les paquets Kubernetes.

QEMU Guest Agent fournit à l'inventaire les informations réseau utilisées pour joindre les VM.

---

## Configuration

### Accès SSH

```bash
cp group_vars/all/local.yml.example \
   group_vars/all/local.yml
```

Puis :

```bash
nano group_vars/all/local.yml
```

Exemple :

```yaml
---
ansible_user: "ansible"
ansible_ssh_private_key_file: "~/.ssh/id_ed25519"
```

---

### Accès Proxmox

```bash
cp inventory/proxmox.env.example \
   inventory/proxmox.env
```

Puis :

```bash
nano inventory/proxmox.env
```

Exemple :

```bash
export PROXMOX_URL="https://proxmox.example.local:8006"
export PROXMOX_USER="ansible@pve"
export PROXMOX_TOKEN_ID="inventory"
export PROXMOX_TOKEN_SECRET="CHANGE_ME"
```

Le `Makefile` charge ce fichier avant les commandes utilisant l'inventaire dynamique.

---

## Variables Kubernetes

Les paramètres du cluster sont définis dans :

```text
group_vars/all/kubernetes.yml
```

| Variable | Rôle |
|---|---|
| `kubernetes_version` | version Kubernetes utilisée |
| `kubernetes_pod_cidr` | réseau des Pods |
| `kubernetes_service_cidr` | réseau des Services |
| `kubernetes_user` | utilisateur recevant le kubeconfig |
| `calico_version` | version de Calico |

`kubernetes_user` est dérivé de :

```yaml
kubernetes_user: "{{ ansible_user }}"
```

afin de ne pas coder un utilisateur personnel directement dans le playbook.

---

## Mise en route

Vérifier l'inventaire :

```bash
make list
```

Tester la connectivité :

```bash
make ping
```

Simuler le déploiement :

```bash
make check
```

Lancer le déploiement :

```bash
make run
```

Après le déploiement :

```bash
kubectl get nodes -o wide
kubectl get pods -A
```

---

## Commandes principales

| Commande | Action |
|---|---|
| `make help` | affiche les commandes disponibles |
| `make list` | affiche l'inventaire sous forme d'arbre |
| `make inventory` | affiche l'inventaire complet |
| `make hosts GROUP=tag_k8s` | liste les nœuds d'un groupe |
| `make ping` | teste tous les nœuds |
| `make ping TAG=<GROUP>` | teste uniquement un groupe |
| `make check` | simule le déploiement |
| `make check TAG=<GROUP>` | simule sur un groupe |
| `make run` | lance le playbook complet |
| `make run TAG=<GROUP>` | limite l'exécution à un groupe |

Deux paramètres sont utilisés :

```text
GROUP=  → utilisé avec make hosts
           pour afficher les membres d'un groupe

TAG=    → utilisé avec ping, check et run
           pour limiter l'exécution Ansible
```

---

## Ajouter un worker

Ajouter un nœud ne nécessite pas de modifier l'inventaire Git.

1. créer la VM dans Proxmox ;
2. activer QEMU Guest Agent ;
3. configurer son accès SSH ;
4. ajouter les tags `ansible`, `k8s` et `k8s-worker` ;
5. vérifier sa découverte avec :

```bash
make list
```

6. tester la connexion :

```bash
make ping TAG=tag_k8s_worker
```

7. lancer le playbook sur les workers :

```bash
make run TAG=tag_k8s_worker
```

La VM est découverte automatiquement et rejoint le cluster.

---

## Sécurité

La configuration propre à l'environnement reste hors du dépôt.

### Fichiers locaux

```text
group_vars/all/local.yml
inventory/proxmox.env
```

Ils contiennent les paramètres SSH et les informations d'accès à l'API Proxmox.

Ils sont exclus par `.gitignore`.

### Fichiers publics

```text
group_vars/all/local.yml.example
inventory/proxmox.env.example
```

Ils contiennent uniquement des valeurs génériques et des placeholders.

La commande de jointure kubeadm est masquée dans les sorties Ansible avec :

```yaml
no_log: true
```

---

## Compétences mises en œuvre

| Domaine | Mise en pratique |
|---|---|
| **Infrastructure as Code** | automatisation reproductible du cluster avec Ansible |
| **Inventaire dynamique** | découverte des VM via l'API Proxmox et groupes dérivés des tags |
| **Kubernetes** | `kubeadm init`, kubelet, kubectl et jointure automatisée des workers |
| **Runtime de conteneurs** | containerd et cgroups systemd |
| **Réseau Kubernetes** | CNI Calico et alignement du réseau des Pods |
| **Administration Linux** | swap, modules kernel, `sysctl`, APT et `dpkg_selections` |
| **Proxmox VE** | API, tags et QEMU Guest Agent |
| **Gestion des secrets** | configuration locale séparée et `no_log` sur le token de jointure |
| **Idempotence / réentrance** | contrôles d'état avant initialisation ou jointure |

---

## Contexte

Projet personnel réalisé dans un homelab Proxmox.

Il s'intègre avec d'autres briques de la même infrastructure, dont une PKI interne basée sur Step-CA et une plateforme de monitoring.

---

## Licence

MIT — voir [LICENSE](LICENSE).