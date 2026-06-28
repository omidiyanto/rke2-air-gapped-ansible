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
├── inventory/hosts.yml          # Node inventory
├── group_vars/all.yml           # Centralized variables (EDIT THIS)
├── playbooks/
│   ├── 00-common.yml            # OS prereqs (NTP, sysctl) - disabled by default
│   ├── 01-download.yml          # Download artifacts to localhost
│   ├── 02-install.yml           # Full cluster installation
│   ├── 03-upgrade.yml           # Rolling upgrade
│   ├── 04-destroy.yml           # Cluster teardown
│   ├── 05-add-node.yml          # Add a new node
│   ├── 06-remove-node.yml       # Remove a node
│   └── 07-cilium-config.yml     # Update Cilium config
├── site.yml                     # Master entrypoint
├── roles/
│   ├── common/                  # NTP, sysctl, firewall, swap
│   ├── download/                # Download artifacts to localhost
│   ├── distribute/              # SCP artifacts to targets
│   ├── rke2-server/             # RKE2 server install + config
│   ├── rke2-agent/              # RKE2 agent install + config
│   ├── haproxy/                 # HAProxy load balancer
│   ├── upgrade/                 # Rolling upgrade logic
│   ├── token/                   # Cluster join token management
│   ├── destroy/                 # Cluster teardown
│   └── validate/                # Health checks
├── configs/                     # Reference config files
│   ├── config.yaml
│   ├── registries.yaml
│   └── rke2-cilium-config.yaml
└── versions/                    # Downloaded RKE2 artifacts
    └── v1.35.3+rke2r3/
```

## Quick Start

### 1. Configure Variables

Edit `group_vars/all.yml`:

```yaml
# Change RKE2 version (for upgrades)
rke2_version: "v1.35.3+rke2r3"

# Network settings
cluster_cidr: "100.64.0.0/16"
service_cidr: "100.65.0.0/16"

# Load balancer
haproxy_vip: "10.255.255.100"
```

### 2. Download Artifacts

```bash
ansible-playbook playbooks/01-download.yml
```

### 3. Install Cluster

```bash
ansible-playbook playbooks/02-install.yml
```

### 4. Verify

```bash
ssh root@10.255.255.101 "kubectl get nodes"
```

## Operations

### Upgrade RKE2

1. Update version in `group_vars/all.yml`:
   ```yaml
   rke2_version: "v1.35.4+rke2r1"  # New version
   ```

2. Download new artifacts:
   ```bash
   ansible-playbook playbooks/01-download.yml
   ```

3. Rolling upgrade:
   ```bash
   ansible-playbook playbooks/03-upgrade.yml
   ```

### Add a Worker Node

1. Add node to `inventory/hosts.yml`:
   ```yaml
   rke2_agents:
     hosts:
       cpranchw03:
         ansible_host: 10.255.255.113
         rke2_node_ip: "10.255.255.113"
   ```

2. Run add-node playbook:
   ```bash
   ansible-playbook playbooks/05-add-node.yml -e node_name=cpranchw03
   ```

### Remove a Worker Node

```bash
ansible-playbook playbooks/06-remove-node.yml -e node_name=cpranchw02
```

### Update Cilium Configuration

1. Edit variables in `group_vars/all.yml` (Cilium section)

2. Apply:
   ```bash
   ansible-playbook playbooks/07-cilium-config.yml
   ```

### Destroy Cluster

```bash
ansible-playbook playbooks/04-destroy.yml
```

## Key Features

### Idempotency

- **Download**: Skips if artifacts already exist locally
- **Distribution**: Uses `.version_marker` files to track installed version on each node. Skips if version matches
- **Install**: Uses Ansible `creates:` parameter to skip if binary already exists
- **Config**: Uses `template` with `notify` to only restart on actual changes

### Strict Validation

Every operation checks existing state before making changes:
- Version comparison before distribution
- Service status before start/stop
- Binary existence before install
- Cluster health after every operation

### Centralized Configuration

Single file `group_vars/all.yml` controls everything:
- RKE2 version
- Network CIDRs (pod, service)
- Cilium options (device, MTU, operator replicas)
- HAProxy settings
- NTP/firewall (disabled by default)

### Rolling Upgrades

- Servers upgrade one at a time (`serial: 1`)
- First server always upgrades first
- Workers upgrade in batches of 2 (`serial: 2`)
- Cluster validated after upgrade completes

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
| `cluster_cidr` | `100.64.0.0/16` | Pod network CIDR |
| `service_cidr` | `100.65.0.0/16` | Service network CIDR |
| `cni` | `cilium` | CNI plugin |
| `haproxy_vip` | `10.255.255.100` | HAProxy VIP for API LB |
| `haproxy_api_port` | `6443` | Kubernetes API port |
| `disable_kube_proxy` | `true` | Disable kube-proxy (Cilium replaces it) |
| `ntp_enabled` | `false` | Enable NTP configuration |
| `firewall_enabled` | `false` | Enable firewall rules |
| `validate_cluster` | `true` | Run health checks after install |

## Troubleshooting

### Check Cluster Status

```bash
ssh root@10.255.255.101 "kubectl get nodes -o wide"
ssh root@10.255.255.101 "kubectl get pods -n kube-system"
```

### Check RKE2 Service

```bash
ssh root@10.255.255.101 "systemctl status rke2-server"
ssh root@10.255.255.111 "systemctl status rke2-agent"
```

### View Logs

```bash
ssh root@10.255.255.101 "journalctl -u rke2-server -f"
```

### Validate Cilium

```bash
ssh root@10.255.255.101 "kubectl get pods -n kube-system -l app.kubernetes.io/name=cilium"
ssh root@10.255.255.101 "kubectl exec -n kube-system -l app.kubernetes.io/name=cilium-operator -- cilium status"
```
