# Build the cluster

[Back to README](../README.md) | [Previous: Prepare the nodes](01-prepare-nodes.md) | [Next: MetalLB (load balancer)](03-metallb.md)

## 2.1 Initialize the cluster

> **Master only**

**Why:** with every prerequisite in place, `kubeadm init` bootstraps the control plane: the API server, etcd, the scheduler and the controller manager.

Instead of passing flags such as `--pod-network-cidr`, this cluster uses a config file, [`configs/kubeadm/kubeadm.yaml`](../configs/kubeadm/kubeadm.yaml). Each VM has two networks, and by default Kubernetes picks the one with the default route (the NAT Network). The config file pins everything to the host-only network:

```yaml
apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: 192.168.122.20
nodeRegistration:
  name: k8s-master1
  kubeletExtraArgs:
    - name: node-ip
      value: 192.168.122.20
timeouts:
  controlPlaneComponentHealthCheck: 10m0s
  kubeletHealthCheck: 10m0s
  kubernetesAPICall: 2m0s
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
networking:
  podSubnet: 10.244.0.0/16
```

| Setting | Value | What it does |
|---|---|---|
| `advertiseAddress` | 192.168.122.20 | The API server listens on the host-only network |
| `node-ip` | 192.168.122.20 | The master registers with its host-only IP, not the NAT IP |
| `timeouts` | 10m / 2m | Extra time for slow VMs, so init doesn't give up early |
| `podSubnet` | 10.244.0.0/16 | IP range for pods. The CNI plugin uses it, and it doesn't overlap any real network |

Save the file on the master as `kubeadm.yaml`, then run init:

```bash
kubeadm init --config kubeadm.yaml
```

Set up `kubectl` so it can talk to the new cluster:

```bash
mkdir -p $HOME/.kube
cp /etc/kubernetes/admin.conf $HOME/.kube/config
```

**Check:**

```bash
kubectl get nodes
```

The master shows up as `NotReady`. That's expected until a CNI plugin is installed.

## 2.2 Join the worker

**Why:** the worker joins the cluster with a token from the master. The worker has no `kubeadm.yaml`, so its kubelet also needs to be pinned to the host-only IP first.

### 2.2.1 Print the join command

> **Master only**

```bash
kubeadm token create --print-join-command
```

Output (don't type this, copy the whole line from your own terminal):

```
kubeadm join 192.168.122.20:6443 --token <token> --discovery-token-ca-cert-hash sha256:<hash>
```

### 2.2.2 Pin the worker's kubelet to the host-only IP

> **Worker only**

Without this, the worker registers with its NAT Network IP (10.10.10.21):

```bash
echo "KUBELET_EXTRA_ARGS=--node-ip=192.168.122.21" > /etc/default/kubelet
systemctl restart kubelet
```

### 2.2.3 Join the cluster

> **Worker only**

Paste and run the exact `kubeadm join ...` line you copied in 2.2.1.

### 2.2.4 Check

> **Master only**

```bash
kubectl get nodes -o wide
```

Both nodes show up, with `INTERNAL-IP` 192.168.122.20 and 192.168.122.21. They stay `NotReady` until the CNI plugin is installed.

## 2.3 Install Calico (CNI)

> **Master only**

**Why:** Kubernetes doesn't ship pod networking. A CNI plugin gives every pod an IP and routes traffic between pods on different nodes. Until one is installed, the nodes stay `NotReady` and CoreDNS stays `Pending`.

Source: [Calico on-premises install (docs.tigera.io)](https://docs.tigera.io/calico/latest/getting-started/kubernetes/self-managed-onprem/onpremises#install-calico-with-kubernetes-api-datastore-50-nodes-or-less), the manifest method with the Kubernetes API datastore (50 nodes or less).

Download the Calico manifest:

```bash
curl https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml -O
```

No edits are needed for the pod CIDR. With kubeadm, Calico reads it from the cluster config (`10.244.0.0/16` from step 2.1).

Apply it:

```bash
kubectl apply -f calico.yaml
```

Pin Calico to the host-only interface. Each node has two interfaces, and Calico auto-detects which one to use. Auto-detection can change with interface order or a new Calico version, so set it explicitly:

```bash
kubectl set env daemonset/calico-node -n kube-system IP_AUTODETECTION_METHOD=interface=enp0s8
```

**Check which IP Calico uses:**

```bash
kubectl get nodes -o custom-columns=NAME:.metadata.name,CALICO-IP:.metadata.annotations.projectcalico\\.org/IPv4Address
```

Output (don't type this, it's what you should see):

```
NAME          CALICO-IP
k8s-master1   192.168.122.20/24
k8s-worker1   192.168.122.21/24
```

**Check the cluster:** wait a minute or two, then:

```bash
kubectl get nodes -o wide
```

Output (don't type this, it's what you should see):

```
NAME          STATUS   ROLES           AGE   VERSION   INTERNAL-IP      EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION             CONTAINER-RUNTIME
k8s-master1   Ready    control-plane   21d   v1.37.2   192.168.122.20   <none>        Ubuntu 26.04.1 LTS   7.0.0-43-generic (amd64)   containerd://2.4.2
k8s-worker1   Ready    <none>          21d   v1.37.2   192.168.122.21   <none>        Ubuntu 26.04.1 LTS   7.0.0-43-generic (amd64)   containerd://2.4.2
```

```bash
kubectl get pods -n kube-system -o wide
```

All pods should be `Running`. The `calico-node` pods show the node IPs (192.168.122.x), and CoreDNS gets a pod IP from 10.244.x.x.

## 2.4 Test the cluster

> **Master only**

**Why:** `Ready` nodes don't prove the cluster works end to end. These tests check a real workload, a Service, access from the host PC, pod-to-pod traffic across nodes (Calico) and DNS (CoreDNS).

### 2.4.1 Deploy nginx and expose it with a NodePort

Create an nginx deployment:

```bash
kubectl create deployment web --image=nginx
```

Expose it on a port on every node:

```bash
kubectl expose deployment web --type=NodePort --port=80
```

**Check:** the pod is `Running` (on `k8s-worker1`, since the master doesn't run normal pods), and the Service has a port in the 30000-32767 range:

```bash
kubectl get pods -o wide
kubectl get svc web
```

The `PORT(S)` column shows something like `80:31234/TCP`. The second number is the NodePort.

### 2.4.2 Open it from the host PC

In a browser on Windows, open either node's IP with the NodePort:

```
http://192.168.122.20:<nodeport>
http://192.168.122.21:<nodeport>
```

Both show the **"Welcome to nginx!"** page. A NodePort listens on every node, so the master's IP works even though the pod runs on the worker.

### 2.4.3 Pod-to-pod across nodes and DNS

Start a test pod on the **master**, so it's on a different node from nginx. `nodeName` places it there directly:

```bash
kubectl run test --image=busybox:1.36 --restart=Never \
  --overrides='{"spec":{"nodeName":"k8s-master1"}}' -- sleep 3600
```

Reach the nginx pod by its pod IP. This traffic crosses nodes, so it tests Calico:

```bash
WEB_IP=$(kubectl get pod -l app=web -o jsonpath='{.items[0].status.podIP}')
kubectl exec test -- wget -qO- $WEB_IP | head -4
```

Resolve a cluster name. This tests CoreDNS:

```bash
kubectl exec test -- nslookup kubernetes.default
```

Reach nginx by its Service name. This tests DNS and the Service together:

```bash
kubectl exec test -- wget -qO- http://web | head -4
```

**Check:** both `wget` commands print the start of the nginx HTML page, and `nslookup` returns an address for `kubernetes.default.svc.cluster.local`.

### 2.4.4 Clean up

```bash
kubectl delete pod test
kubectl delete svc,deployment web
```

---

[Back to README](../README.md) | [Previous: Prepare the nodes](01-prepare-nodes.md) | [Next: MetalLB (load balancer)](03-metallb.md)

