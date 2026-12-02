# Prepare the nodes

[Back to README](../README.md) | [Next: Build the cluster](02-build-cluster.md)

## 1.1 VMs

| Node | Role | OS | vCPU | RAM | Disk |
|---|---|---|---|---|---|
| `k8s-master1` | Control plane | Ubuntu 26.04.1 LTS | 2 | 4 GB | 25 GB |
| `k8s-worker1` | Worker | Ubuntu 26.04.1 LTS | 2 | 4 GB | 25 GB |

### Cloned VMs: reset the machine ID

> **Every cloned node** (skip on the original VM)

**Why:** a VirtualBox clone keeps the original VM's `/etc/machine-id`. Kubernetes expects every node to be unique, and duplicate IDs confuse systemd, journald and DHCP.

```bash
rm -f /etc/machine-id /var/lib/dbus/machine-id
systemd-machine-id-setup
reboot
```

**Check:** run on each node. Every node must print a different value.

```bash
cat /etc/machine-id
```

## 1.2 Network design

Each VM has two adapters. The cluster runs on the **host-only** network. The **NAT Network** is only for internet.

| Adapter | VirtualBox mode | Interface | Subnet | Used for |
|---|---|---|---|---|
| Adapter 1 | NAT Network | `enp0s3` | 10.10.10.0/24 | Internet only (default route) |
| Adapter 2 | Host-only | `enp0s8` | 192.168.122.0/24 | Cluster traffic, SSH, access from the host PC |

| Node | `enp0s3` (NAT Network) | `enp0s8` (host-only) |
|---|---|---|
| `k8s-master1` | 10.10.10.20 | 192.168.122.20 |
| `k8s-worker1` | 10.10.10.21 | 192.168.122.21 |

## 1.3 Static IPs with netplan

> **All nodes**

**Why:** Kubernetes nodes need IPs that never change. If a node's IP moves, its certificates and cluster registration stop matching.

Copy [`configs/netplan/master.yaml`](../configs/netplan/master.yaml) or [`configs/netplan/worker.yaml`](../configs/netplan/worker.yaml) to `/etc/netplan/01-k8s.yaml` on the matching node, then:

```bash
chmod 600 /etc/netplan/01-k8s.yaml
netplan generate
netplan apply
```

`netplan generate` must print nothing.

## 1.4 /etc/hosts

> **All nodes**

**Why:** the nodes find each other by name, so each name must point to its host-only IP.

Set each node's hostname first. The node registers in Kubernetes under this name:

```bash
hostnamectl set-hostname k8s-master1    # on the master
hostnamectl set-hostname k8s-worker1    # on the worker
```

Ubuntu adds a `127.0.1.1 <hostname>` line by default, which makes a node resolve its own name to loopback. Remove it and any old entries for these names:

```bash
sed -i '/k8s-master1\|k8s-worker1/d' /etc/hosts
```

Add both nodes:

```bash
cat <<EOF >> /etc/hosts
192.168.122.20  k8s-master1
192.168.122.21  k8s-worker1
EOF
```

Check:

```bash
getent hosts k8s-master1 k8s-worker1
```

Ping each other by name:

```bash
ping -c 4 k8s-worker1    # on the master
ping -c 4 k8s-master1    # on the worker
```

## 1.5 Disable swap

> **All nodes**

**Why:** reading memory from swap is far slower than from RAM (up to about 1000x), so a node that starts swapping slows every pod on it. Swap also breaks Kubernetes' QoS tiers: a pod that was promised memory can suddenly stall because another process pushed it into swap. The rule of thumb is to keep swap off.

Turn swap off now (this lasts only until the next reboot):

```bash
swapoff -a
```

Make it permanent by commenting out the swap entry in `/etc/fstab`, then reboot:

```bash
sed -i '/ swap / s/^/#/' /etc/fstab
reboot
```

**Check:** the `Swap` row should be all zeros.

```bash
free -h
```

## 1.6 Kernel modules and sysctl

> **All nodes**

**Why:** Kubernetes networking needs two kernel modules:

| Module | Purpose |
|---|---|
| `overlay` | Layered filesystem that containerd uses for container images |
| `br_netfilter` | Lets iptables see and filter traffic crossing a Linux bridge (pod traffic) |

List the modules so they load on every boot, then load them now:

```bash
cat <<EOF | tee /etc/modules-load.d/k8s.conf
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter
```

**Check:** both modules should be listed.

```bash
lsmod | grep -E "overlay|br_netfilter"
```

Next, set the kernel parameters for bridge networking and IP forwarding. The first two send bridged traffic through iptables (which kube-proxy relies on), and the third lets the node route packets between pods and the network:

```bash
cat <<EOF | tee /etc/sysctl.d/k8s.conf
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system
```

**Check:** all three values should return `1`.

```bash
sysctl net.bridge.bridge-nf-call-iptables net.bridge.bridge-nf-call-ip6tables net.ipv4.ip_forward
```

## 1.7 Install containerd

> **All nodes**

**Why:** Kubernetes needs a CRI-compatible container runtime to actually run containers. containerd is the standard choice, and Docker's apt repo ships the latest stable build (`containerd.io`).

Install the prerequisites:

```bash
apt update
apt install -y ca-certificates curl gnupg
```

Add Docker's GPG key, so apt can verify the packages:

```bash
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg
```

Add Docker's apt repo for this Ubuntu release:

```bash
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/ubuntu \
$(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
tee /etc/apt/sources.list.d/docker.list > /dev/null
```

Install containerd:

```bash
apt update && apt install -y containerd.io
```

**Check:**

```bash
containerd --version
```

Output (don't type this, it's what you should see):

```
root@k8s-master1:~# containerd --version
containerd containerd v2.4.2 b7a25261e029d68978bbf290df0a62fc819b3c51
```

## 1.8 Configure containerd for cgroup v2

> **All nodes**

**Why:** cgroups (control groups) are the Linux kernel feature that limits and accounts for CPU, memory and I/O per process. Kubernetes uses them to:

- enforce pod resource requests and limits
- stop one pod from eating the whole node
- report usage through `kubectl top`
- let the kubelet manage the container lifecycle

Ubuntu already runs cgroup v2 (better memory management, rootless container support). What matters is that **containerd and the kubelet use the same cgroup driver**, and `systemd` is the recommended one.

Generate containerd's default config file:

```bash
containerd config default | tee /etc/containerd/config.toml > /dev/null
```

Switch it to the systemd cgroup driver:

```bash
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
```

**Check:**

```bash
grep SystemdCgroup /etc/containerd/config.toml
```

Output (don't type this, it's what you should see):

```
root@k8s-master1:~# grep SystemdCgroup /etc/containerd/config.toml
            SystemdCgroup = true
```

Restart containerd to load the new config, and enable it at boot:

```bash
systemctl restart containerd
systemctl enable containerd
systemctl is-active containerd    # active
```

## 1.9 Install kubeadm, kubelet and kubectl

> **All nodes**

**Why:** these are the three core Kubernetes packages.

| Package | What it does |
|---|---|
| `kubeadm` | Bootstraps the cluster (init on the master, join on workers) |
| `kubelet` | Runs on every node and manages the containers for each pod |
| `kubectl` | Command-line tool for talking to the cluster |

Source: [Installing kubeadm (kubernetes.io)](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/). This cluster uses **v1.37**.

Install the packages needed to use the Kubernetes apt repo:

```bash
apt-get update
apt-get install -y apt-transport-https ca-certificates curl gpg
```

Download the repo's signing key. The same key works for every Kubernetes version, so the version in the URL doesn't matter here:

```bash
curl -fsSL https://pkgs.k8s.io/core:/stable:/v1.37/deb/Release.key | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
```

Add the Kubernetes apt repo. Each repo holds only one minor version, so to install a different version, change `v1.37` in the URL:

```bash
echo 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v1.37/deb/ /' | tee /etc/apt/sources.list.d/kubernetes.list
```

Install the three packages and pin their version, so a normal `apt upgrade` can't upgrade the cluster by accident:

```bash
apt-get update
apt-get install -y kubelet kubeadm kubectl
apt-mark hold kubelet kubeadm kubectl
```

Enable the kubelet so it starts at boot:

```bash
systemctl enable --now kubelet
```

The kubelet now restarts every few seconds. That's expected: it waits in a crash loop until `kubeadm init` or `kubeadm join` tells it what to do.

**Check:**

```bash
kubeadm version -o short
```

Output (don't type this, it's what you should see):

```
v1.37.2
```

---

[Back to README](../README.md) | [Next: Build the cluster](02-build-cluster.md)

