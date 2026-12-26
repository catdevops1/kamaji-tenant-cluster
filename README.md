# kamaji-tenant-cluster

Kubernetes clusters whose control planes run as pods inside another cluster.

I use [Kamaji](https://github.com/clastix/kamaji) on my main cluster to host the control planes, and virtual machines on Proxmox as the workers. A new cluster needs one YAML file and one VM. It doesn't need another control plane machine.

I built it because I wanted a place to try upgrades and network changes before they reach the cluster that runs my real applications.

**Status:** two clusters are running, `dev` and `test`, each with its own control plane and worker.

## How it fits together

```mermaid
flowchart LR
  subgraph main[Main cluster]
    kamaji[Kamaji] -->|builds| dev
    subgraph ns[Namespace tenant-dev]
      dev[dev control plane<br/>API server, scheduler,<br/>controller-manager, konnectivity]
    end
    subgraph ns2[Namespace tenant-test]
      test[test control plane]
    end
    kamaji -->|builds| test
    dev -->|stores its data in| etcd[(kamaji-etcd)]
    test --> etcd
  end
  subgraph pve[Proxmox host]
    drone[tenant-drone1<br/>worker VM]
    drone2[tenant-drone2<br/>worker VM]
  end
  drone -->|192.168.4.201| dev
  drone2 -->|192.168.4.202| test
```

From the main cluster, the control plane of `dev` is a pod:

```
$ kubectl -n tenant-dev get tenantcontrolplane,pods
NAME                                       VERSION   STATUS   CONTROL-PLANE ENDPOINT
tenantcontrolplane.kamaji.clastix.io/dev   v1.36.8   Ready    192.168.4.201:6443

NAME                       READY   STATUS
pod/dev-57c88994d7-5crfk   4/4     Running
```

From inside `dev`, there is only the worker:

```
$ kubectl --kubeconfig ~/.kube/dev.kubeconfig get nodes
NAME            STATUS   VERSION
tenant-drone1   Ready    v1.36.8
```

## What's here

| Path | What it does |
|---|---|
| `proxmox/` | Builds the VM template and clones workers from it |
| `ansible/` | Turns a fresh Ubuntu VM into a node that is ready for `kubeadm join` |
| `argocd/kamaji-app.yaml` | Installs Kamaji through Argo CD |
| `argocd/tenant-*-app.yaml` | Creates one tenant cluster each |
| `kamaji/storageclass.yaml` | SSD-only storage for the tenants' etcd |
| `tenants/` | The control plane of each tenant cluster |
| `addons/` | What gets installed inside a tenant cluster, such as Flannel |

## Create a cluster

The main cluster already has Argo CD, cert-manager, MetalLB and Longhorn. The addresses and node names in this repo are mine, so change them first.

**1. Create the worker VM.** The scripts run on the Proxmox host, so copy them there first:

```bash
scp proxmox/*.sh root@pve-borg:
ssh root@pve-borg ./create-template.sh
ssh root@pve-borg ./create-worker.sh 107 tenant-drone1 192.168.4.107/22 192.168.4.1
```

**2. Prepare it for Kubernetes.** Add the VM to `ansible/inventory.ini`, then run the playbook for that machine only. It refuses to touch a machine that already belongs to a cluster:

```bash
cd ansible && ansible-playbook prep-worker.yml --limit tenant-drone1 && cd ..
```

**3. Install Kamaji**, only once for all clusters:

```bash
kubectl apply -f argocd/kamaji-app.yaml
```

**4. Create the control plane:**

```bash
kubectl apply -f argocd/tenant-dev-app.yaml
kubectl -n tenant-dev get tenantcontrolplane
```

**5. Save its kubeconfig**, outside this repo:

```bash
kubectl -n tenant-dev get secret dev-admin-kubeconfig \
  -o jsonpath='{.data.admin\.conf}' | base64 -d > ~/.kube/dev.kubeconfig
chmod 600 ~/.kube/dev.kubeconfig
```

**6. Join the worker.** I check that the join command points to the tenant's address and not to the main cluster before I run it:

```bash
JOIN=$(kubeadm --kubeconfig ~/.kube/dev.kubeconfig token create --ttl 1h --print-join-command)
echo "$JOIN" | awk '{print $3}'     # must be 192.168.4.201:6443
ssh cat@tenant-drone1 "sudo $JOIN"
```

**7. Install the pod network:**

```bash
kubectl --kubeconfig ~/.kube/dev.kubeconfig apply -f addons/flannel.yaml
```

For another cluster, copy `tenants/dev/` and `argocd/tenant-dev-app.yaml`, change the name, namespace and address, push, and repeat the steps without step 3 and without building the template again. `test` runs from the same steps.

I take a VM snapshot before steps 2 and 6, so I can go back and repeat a step instead of repairing it. A snapshot only covers the worker. The state of the cluster is in etcd, on the main cluster.

## Choices

- **One etcd member, two copies of its disk.** Only two of my nodes have SSD storage, and three members would need three. If the node running etcd fails, the tenant APIs are down until it starts on the other node. In production I would run three members on local disks in different zones.
- **SSD disks only.** etcd waits for the disk on every write. Without the disk selector, a copy could land on a slow disk and hold back every write.
- **Pinned versions.** The chart installs the `latest` image by default. I pin the chart to a commit and the image to a release.
- **A fixed address per tenant.** The address ends up in certificates and in the workers' configuration, so I set it instead of letting MetalLB choose.
- **`prune: false`.** Removing a file from Git never deletes a cluster.
- **Flannel first.** It is what my main cluster runs, so replacing it with Cilium on `dev` will be a rehearsal for the real change.

## Problems I ran into

**Cordoning a node doesn't stop MetalLB from using it.** One of my nodes was cordoned because its network link was unreliable. MetalLB still picked it to announce the address of `dev`, so all traffic from the worker would have crossed that link. Cordon only tells the scheduler not to place new pods, and the MetalLB speaker was already running there. This label keeps the addresses away:

```bash
kubectl label node <node> node.kubernetes.io/exclude-from-external-load-balancers=true
```

**Test a link for hours, not minutes.** Five minutes of ping to that node showed no loss. Ten hours showed 1.1%, and the end of the log had gaps of several seconds in a row. That is what breaks API connections, and an average doesn't show it.

**Healthy and OutOfSync can both be true.** Argo CD reported a difference in the etcd StatefulSet although nothing was wrong. Comparing on the server side (`ServerSideDiff=true`) solved it. I didn't want to get used to seeing yellow.

**A node that shows Ready can already be down.** I rebooted a worker, and for a while the cluster still listed the node as Ready and its pods as Running. The control plane only marks a node NotReady after it has missed its reports for a while. After the reboot, the restart count was the proof that the pods had really come back.

**Keep tenant add-ons out of `tenants/`.** Argo CD applies that folder to the main cluster, because that is where the control planes run. Flannel in there would have been applied to the main cluster's own network.

**Check which SSH keys you copy.** `ssh-copy-id` copied every key my agent had loaded, including one made for a deployment tool. I removed it from the hosts.

## Next

- Time a new cluster from start to finish
- Replace Flannel with Cilium on `dev`
- Create the VMs with Terraform
- Restore a database backup into a tenant cluster to prove that it works

No kubeconfigs, join tokens or keys are stored in this repo.
