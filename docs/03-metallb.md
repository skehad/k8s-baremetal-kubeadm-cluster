# MetalLB (load balancer)

[Back to README](../README.md) | [Previous: Build the cluster](02-build-cluster.md) | [Next: Traefik (ingress controller)](04-traefik.md)

> **Master only**

**Why:** on a cloud, a Service of `type: LoadBalancer` gets an external IP from the cloud provider. On bare metal nothing hands out that IP, so the Service stays `<pending>` forever. MetalLB fills that gap: it gives LoadBalancer Services an IP from a pool you choose, and in **L2 mode** the node that owns the IP answers ARP for it, so the host PC can reach it directly.

Source: [MetalLB installation (metallb.io)](https://metallb.io/installation/). This cluster uses **v0.16.2, native mode, L2**.

## 3.1 Check the kube-proxy mode

```bash
kubectl get cm kube-proxy -n kube-system -o yaml | grep -E "^\s+mode:|strictARP"
```

Output (don't type this, it's what you should see):

```
      strictARP: false
    mode: iptables
```

> **Optional, only if `mode` is `ipvs`:** set `strictARP: true`. In IPVS mode every node puts LoadBalancer IPs on a dummy interface and answers ARP for them, which fights MetalLB. This cluster uses the kubeadm default, **iptables**, so this step is skipped:
>
> ```bash
> kubectl get configmap kube-proxy -n kube-system -o yaml | \
> sed -e "s/strictARP: false/strictARP: true/" | \
> kubectl apply -f - -n kube-system
> ```

## 3.2 Install MetalLB

The page offers two manifests. **FRR-K8s mode** adds a full BGP stack (BFD, IPv6). **Native mode** is lighter and enough for L2, so this cluster uses native.

Download the manifest, so the exact version stays on the master:

```bash
mkdir -p /root/metallb && cd /root/metallb
curl -fsSL https://raw.githubusercontent.com/metallb/metallb/v0.16.2/config/manifests/metallb-native.yaml -o 01-metallb-native-v0.16.2.yaml
kubectl apply -f 01-metallb-native-v0.16.2.yaml
```

Wait until the controller and the speakers are ready:

```bash
kubectl get pods -n metallb-system -o wide
```

There's one `controller` pod and one `speaker` pod per node, all `Running`.

## 3.3 Give MetalLB an IP pool

The pool must be on the **host-only network** (so the host PC can reach it), and outside the node IPs and any DHCP range. This cluster uses 192.168.122.100-110 (11 IPs).

Save this file and the ones in 3.4 and 3.6 in `/root/metallb`, next to the manifest from 3.2.

[`configs/metallb/02-ipaddresspool.yaml`](../configs/metallb/02-ipaddresspool.yaml):

```yaml
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: lab-pool
  namespace: metallb-system
spec:
  addresses:
    - 192.168.122.100-192.168.122.110
```

## 3.4 Announce the pool in L2 mode

[`configs/metallb/03-l2advertisement.yaml`](../configs/metallb/03-l2advertisement.yaml):

```yaml
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: lab-l2
  namespace: metallb-system
spec:
  ipAddressPools:
    - lab-pool
```

Apply both:

```bash
kubectl apply -f 02-ipaddresspool.yaml
kubectl apply -f 03-l2advertisement.yaml
```

## 3.5 Check

```bash
kubectl get ipaddresspool,l2advertisement -n metallb-system
```

Output (don't type this, it's what you should see):

```
NAME                                AUTO ASSIGN   AVOID BUGGY IPS   ADDRESSES
ipaddresspool.metallb.io/lab-pool   true          false             ["192.168.122.100-192.168.122.110"]

NAME                                IPADDRESSPOOLS   IPADDRESSPOOL SELECTORS   INTERFACES
l2advertisement.metallb.io/lab-l2   ["lab-pool"]
```

## 3.6 Test with an nginx LoadBalancer

One file holds an nginx Deployment and a `LoadBalancer` Service in front of it: [`configs/metallb/04-lb-test.yaml`](../configs/metallb/04-lb-test.yaml).

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: lb-test
spec:
  replicas: 1
  selector:
    matchLabels:
      app: lb-test
  template:
    metadata:
      labels:
        app: lb-test
    spec:
      containers:
        - name: nginx
          image: nginx
          ports:
            - containerPort: 80
---
apiVersion: v1
kind: Service
metadata:
  name: lb-test
spec:
  type: LoadBalancer
  selector:
    app: lb-test
  ports:
    - port: 80
      targetPort: 80
```

Apply it:

```bash
kubectl apply -f 04-lb-test.yaml
```

Watch the Service. Without MetalLB, `EXTERNAL-IP` would stay `<pending>` forever. With MetalLB, it gets an IP from the pool within a few seconds (press `Ctrl+C` to stop watching):

```bash
kubectl get svc lb-test -w
```

Open `http://<EXTERNAL-IP>` in a browser on the host PC. You should see the **"Welcome to nginx!"** default page, which proves MetalLB announces the IP to the network outside the cluster.

If `EXTERNAL-IP` stays `<pending>`, check that the pool and the L2 advertisement exist (3.5) and that the `controller` pod is `Running`.

Clean up:

```bash
kubectl delete -f 04-lb-test.yaml
```

To remove MetalLB:

```bash
kubectl delete -f 03-l2advertisement.yaml -f 02-ipaddresspool.yaml -f 01-metallb-native-v0.16.2.yaml
```

---

[Back to README](../README.md) | [Previous: Build the cluster](02-build-cluster.md) | [Next: Traefik (ingress controller)](04-traefik.md)

