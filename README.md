# Kubernetes Cluster with kubeadm (Bare-Metal Style)

A two-node Kubernetes cluster built from scratch with `kubeadm` on Ubuntu VMs in Oracle VirtualBox. Every step is written out with why it's needed, the commands, and a check with the expected output.

## What's inside

| Layer | Component | Version |
|---|---|---|
| OS | Ubuntu | 26.04.1 LTS |
| Container runtime | containerd | 2.4.2 |
| Kubernetes | kubeadm, kubelet, kubectl | v1.37.2 |
| Pod network (CNI) | Calico | v3.33.1 |
| Load balancer | MetalLB (L2 mode) | v0.16.2 |
| Ingress controller | Traefik (Helm chart 42.4.1) | v3.7.19 |
| Package manager | Helm | v4.3.2 |
| Storage | local-path provisioner | v0.0.37 |
| Metrics | metrics-server | v0.9.1 |

## The lab

| Node | Role | vCPU | RAM | Disk | Cluster IP (host-only) | Internet (NAT Network) |
|---|---|---|---|---|---|---|
| `k8s-master1` | Control plane | 2 | 4 GB | 25 GB | 192.168.122.20 | 10.10.10.20 |
| `k8s-worker1` | Worker | 2 | 4 GB | 25 GB | 192.168.122.21 | 10.10.10.21 |

All cluster traffic runs on the host-only network. The NAT Network is only for internet access.

## Guides

Follow them in order.

| # | Guide | Covers |
|---|---|---|
| 1 | [Prepare the nodes](docs/01-prepare-nodes.md) | VMs, network, netplan, hosts, swap, kernel modules, containerd, kubeadm packages |
| 2 | [Build the cluster](docs/02-build-cluster.md) | Init, join the worker, Calico, cluster tests |
| 3 | [MetalLB](docs/03-metallb.md) | LoadBalancer IPs on bare metal |
| 4 | [Traefik](docs/04-traefik.md) | Helm, ingress controller, ingress tests |
| 5 | [local-path](docs/05-local-path.md) | Default StorageClass for PVCs |
| 6 | [metrics-server](docs/06-metrics-server.md) | `kubectl top` and HPA metrics |

Each guide's steps carry its number: guide 3 has steps 3.1, 3.2, 3.3 and so on.

## Repo layout

```
.
├── README.md                   this page
├── docs/                       the guides, one file per topic
│   ├── 01-prepare-nodes.md
│   ├── 02-build-cluster.md
│   ├── 03-metallb.md
│   ├── 04-traefik.md
│   ├── 05-local-path.md
│   └── 06-metrics-server.md
└── configs/                    the files the guides use, one folder per component
    ├── netplan/                master.yaml, worker.yaml
    ├── kubeadm/                kubeadm.yaml
    ├── metallb/                pool, L2 advertisement, LB test
    ├── traefik/                values.yaml, install.sh, ingress tests
    ├── local-path/             pvc-test.yaml
    └── metrics-server/         kustomization.yaml
```

Vendor manifests (Calico, MetalLB, local-path, metrics-server) aren't stored here. Each guide downloads them from a pinned version URL.
