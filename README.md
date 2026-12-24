# kamaji-tenant-cluster

Kubernetes clusters whose control planes run as pods inside another cluster.

I use [Kamaji](https://github.com/clastix/kamaji) on my main cluster to host the control planes, and virtual machines as the workers. A new cluster needs one YAML file and one VM, not another master machine.

**Status:** in progress. The first worker is prepared and Kamaji is next.

## How it fits together

```
main cluster                                   Proxmox host
┌───────────────────────────────────────┐      ┌───────────────────┐
│ Kamaji                                │      │                   │
│   ├─ dev control plane  192.168.4.201 │◄─────│ tenant-drone1     │
│   └─ test control plane 192.168.4.202 │      │                   │
│ etcd for both, on SSD storage         │      │                   │
└───────────────────────────────────────┘      └───────────────────┘
```

Each control plane sits behind a MetalLB address, so the pods can move without the workers noticing.

## What's here

| Path | What it does |
|---|---|
| `ansible/` | Turns a fresh Ubuntu VM into a node that is ready for `kubeadm join` |
| `argocd/kamaji-app.yaml` | Installs Kamaji, pinned to a release |
| `argocd/tenant-*-app.yaml` | Creates one tenant cluster each |
| `kamaji/storageclass.yaml` | SSD-only storage for the tenants' etcd |
| `tenants/` | The control plane of each tenant cluster |

## Steps

1. Create an Ubuntu VM.
2. Prepare it: `cd ansible && ansible-playbook prep-worker.yml`
3. Install Kamaji: `kubectl apply -f argocd/kamaji-app.yaml`
4. Create a cluster: `kubectl apply -f argocd/tenant-dev-app.yaml`
5. Join the VM with `kubeadm join`, then install a pod network.

## Choices

- **One etcd member, two copies of its disk.** Three members would use more memory than a small setup needs. If the node running etcd fails, the tenant APIs are down until it starts on the other node.
- **SSD disks only.** Without the disk selector, a copy could land on a slow disk, and etcd is sensitive to slow writes.
- **Pinned versions.** The chart installs `latest` by default.

No kubeconfigs, join tokens or keys are stored here.
