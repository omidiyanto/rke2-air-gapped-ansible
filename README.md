# RKE2 Air-Gapped Deployment with Ansible

Automated, idempotent deployment of RKE2 Kubernetes cluster with Cilium CNI in air-gapped (no internet) environments.

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                  Ansible Controller (localhost)              │
│         Downloads artifacts, orchestrates deployment         │
└─────────────────────────────────────────────────────────────┘
                            │
                    ┌───────┴───────┐
                    │               │
           ┌────────▼──────┐ ┌─────▼──────────┐
           │ HAProxy LB    │ │ RKE2 Servers   │
           │ 10.255.255.100│ │ 10.255.255.101 │ cpranchm01 (init)
           │ API:6443      │ │ 10.255.255.102 │ cpranchm02
           └───────────────┘ │ 10.255.255.103 │ cpranchm03
                             └────────────────┘
                                    │
                             ┌──────▼───────┐
                             │ RKE2 Workers  │
                             │ 10.255.255.111│ cpranchw01
                             │ 10.255.255.112│ cpranchw02
                             └──────────────┘
```

## Directory Structure

```
RKE2-AIR-GAPPED-ANSIBLE/
├── ansible.cfg                  # Ansible configuration
├── inventory/
│   ├── hosts.yml                # Node inventory (edit to add/remove nodes)
│   └── group_vars/all.yml       # Centralized variables (EDIT THIS)
├── playbooks/
│   ├── download.yml             # Download artifacts to localhost
│   ├── common.yml               # OS prereqs (NTP, sysctl, firewall, swap)
│   ├── apply.yml                # Cluster apply (terraform-style — main)
│   └── destroy.yml              # Cluster teardown
├── roles/
│   ├── download/                # Download artifacts from GitHub
│   ├── common/                  # NTP, sysctl, firewall, swap
│   ├── haproxy/                 # HAProxy load balancer
│   ├── distribute/              # SCP artifacts to target nodes
│   ├── rke2-server/             # RKE2 server install + config + upgrade
│   ├── rke2-agent/              # RKE2 agent install + config + upgrade
│   ├── token/                   # Cluster join token management
│   └── destroy/                 # Cluster teardown
└── versions/                    # Downloaded RKE2 artifacts
    └── v1.35.3+rke2r3/
        ├── install.sh
    ├── rke2.linux-amd64.tar.gz
        ├── rke2-images.linux-amd64.tar.zst
        └── rke2-images-cilium.linux-amd64.tar.zst
```

## Quick Start

### 1. Configure Variables

Edit `inventory/group_vars/all.yml`:

```yaml
rke2_version: "v1.35.3+rke2r3"   # Change for upgrades
cluster_cidr: "100.64.0.0/16"
service_cidr: "100.65.0.0/16"
haproxy_vip: "10.255.255.100"
```

### 2. Download Artifacts

```bash
ansible-playbook playbooks/download.yml
```

### 3. Install Cluster

```bash
ansible-playbook playbooks/apply.yml
```

### 4. Verify

```bash
ssh root@<first-server> "/var/lib/rancher/rke2/bin/kubectl get nodes"
```

## How apply.yml Works

One command — like `terraform apply`. Auto-detects everything:

| What | Detection | Action |
|------|-----------|--------|
| **Fresh node** | `rke2 --version` fails → `not_installed` | Distribute → config → install → start |
| **Same version** | installed == desired | Skip everything (idle) |
| **Upgrade** | installed != desired | `killall.sh` → config → images → install → start |
| **New node in inventory** | Present in inventory, missing from K8s | Auto-install + join (via reconcile phase) |
| **Orphaned node** | In K8s, removed from inventory | Auto-cordon → drain → delete |
| **Config drift** | Template checksum changed | Re-deploy config, restart service |
| **Cilium config** | HelmChartConfig file changed | Deploy template, RKE2 reconciles |

All roles are **version-aware**: binary version vs desired version. No unnecessary restarts, no unnecessary copies.

### What apply.yml does (in order)

1. **HAProxy** → deploy/update load balancer config
2. **Distribute** → copy artifacts to all nodes (skip if version marker matches)
3. **RKE2 Servers** → install/upgrade *(serial: 1)*
4. **RKE2 Agents** → install/upgrade
5. **Reconcile** → remove orphaned K8s nodes
6. **Cilium** → deploy HelmChartConfig

## Operations

### Upgrade RKE2

```bash
# 1. Update version
vim inventory/group_vars/all.yml   # rke2_version = "v1.36.2+rke2r1"

# 2. Download new artifacts
ansible-playbook playbooks/download.yml

# 3. Apply — auto-detects version mismatch, does rolling upgrade
ansible-playbook playbooks/apply.yml
```

Servers upgrade one at a time (`serial: 1`), then all agents.

### Add a Node

1. Add node to `inventory/hosts.yml`:
   ```yaml
   rke2_agents:
     hosts:
       cpranchw03:
         ansible_host: 10.255.255.113
         rke2_node_ip: "10.255.255.113"
   ```

2. Run apply — auto-detects new node:
   ```bash
   ansible-playbook playbooks/apply.yml
   ```

### Remove a Node

1. Remove node from `inventory/hosts.yml`
2. Run apply — auto-detects orphan, drains + deletes:
   ```bash
   ansible-playbook playbooks/apply.yml
   ```

### Update Cilium Configuration

1. Edit variables in `inventory/group_vars/all.yml` (Cilium section)
2. Apply:
   ```bash
   ansible-playbook playbooks/apply.yml
   ```

### Destroy Cluster

```bash
ansible-playbook playbooks/destroy.yml
```
Workers first (reversed), then servers, then HAProxy cleanup.
Uses `rke2-killall.sh` → `rke2-uninstall.sh` → directory cleanup.

### OS Prerequisites (optional)

```bash
ansible-playbook playbooks/common.yml
```
Configures NTP, firewalld, sysctl settings, disables swap.

## Key Design Principles

### True Idempotency

Every role does strict state comparison before acting:

```
rke2 --version | awk '{print $3}' → compared with rke2_version in group_vars
       ↓ match?        ↓ no match?
   ▲ OK (idle)         ▲ needs install/upgrade
```

- **Same version?** → skip binary install, skip service restart, skip config
- **Config unchanged?** → `template` reports `ok` → skip restart
- **Artifact version match?** → `.version_marker` → skip all copies
- **HAProxy running?** → `state: started` (no restart if already up)

Result: re-running `apply.yml` on a stable cluster takes ~30 seconds and changes nothing.

### Upgrade = Install

No separate upgrade role. Same `rke2-server` / `rke2-agent` roles handle both:
- Version mismatch triggers: `killall.sh` → config + images → `install.sh` → start
- Version match: everything skipped

### Auto Node Management

- **Add**: just add to inventory. apply.yml detects missing K8s nodes.
- **Remove**: just remove from inventory. apply.yml detects orphans.
- No need for separate add-node/remove-node playbooks.

## Prerequisites

- Ansible 2.12+
- Python 3.8+ on control node
- SSH key-based access to all nodes as root
- `ansible.posix` collection: `ansible-galaxy collection install ansible.posix`

## Collections Required

```bash
ansible-galaxy collection install ansible.posix
ansible-galaxy collection install community.general
```

## Variables Reference

| Variable | Default | Description |
|----------|---------|-------------|
| `rke2_version` | `v1.35.3+rke2r3` | RKE2 version to install |
| `rke2_arch` | `amd64` | Target architecture |
| `cluster_cidr` | `100.64.0.0/16` | Pod network CIDR |
| `service_cidr` | `100.65.0.0/16` | Service network CIDR |
| `cni` | `cilium` | CNI plugin |
| `haproxy_vip` | `10.255.255.100` | HAProxy VIP for API LB |
| `haproxy_api_port` | `6443` | Kubernetes API port |
| `haproxy_registration_port` | `9345` | RKE2 registration port |
| `disable_kube_proxy` | `true` | Disable kube-proxy (Cilium replaces it) |
| `ntp_enabled` | `false` | Enable NTP configuration |
| `firewall_enabled` | `false` | Enable firewall rules |
| `cilium_device` | `eth0` | Cilium primary device |
| `cilium_mtu` | `1500` | Cilium MTU |
| `cilium_operator_replicas` | `2` | Cilium operator replicas |

## Troubleshooting

### Check Cluster Status

```bash
ssh root@<server> "/var/lib/rancher/rke2/bin/kubectl get nodes -o wide"
ssh root@<server> "/var/lib/rancher/rke2/bin/kubectl get pods -n kube-system"
```

### Check RKE2 Service

```bash
ssh root@<server> "systemctl status rke2-server"
ssh root@<agent> "systemctl status rke2-agent"
```

### View Logs

```bash
ssh root@<server> "journalctl -u rke2-server -f"
```

### Validate Cilium

```bash
ssh root@<server> "kubectl get pods -n kube-system -l app.kubernetes.io/name=cilium"
ssh root@<server> "kubectl exec -n kube-system -l app.kubernetes.io/name=cilium-operator -- cilium status"
```

## Playbook Summary

| Playbook | Command | What it does |
|----------|---------|-------------|
| `download.yml` | `ansible-playbook playbooks/download.yml` | Download RKE2 artifacts from GitHub to controller |
| `common.yml` | `ansible-playbook playbooks/common.yml` | OS prerequisites (NTP, firewall, sysctl, swap) |
| **`apply.yml`** | `ansible-playbook playbooks/apply.yml` | **Cluster apply — install/upgrade/add/remove/Cilium** |
| `destroy.yml` | `ansible-playbook playbooks/destroy.yml` | Full cluster teardown |
