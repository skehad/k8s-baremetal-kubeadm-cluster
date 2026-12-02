# metrics-server

[Back to README](../README.md) | [Previous: local-path (storage)](05-local-path.md)

> **Master only**

**Why:** metrics-server collects CPU and memory usage from every kubelet and serves it through the Kubernetes API. Without it, `kubectl top` fails, and a HorizontalPodAutoscaler (HPA) can't scale anything because it has no numbers to act on.

Source: [kubernetes-sigs/metrics-server (GitHub)](https://github.com/kubernetes-sigs/metrics-server). This cluster uses **v0.9.1**.

## 6.1 The kubelet certificate problem

metrics-server talks to each kubelet over HTTPS and checks its certificate. On a kubeadm cluster, the kubelets use **self-signed** serving certificates by default, so the check fails and metrics-server never becomes ready.

The lab fix is the `--kubelet-insecure-tls` flag, which skips that check. Instead of editing the official manifest, a **Kustomize patch** adds the flag on top of it, so the vendor file stays untouched and upgrading means swapping one file.

> In production, turn on `serverTLSBootstrap: true` in the kubelet config and approve the kubelet CSRs instead, so the certificates are properly signed and the flag isn't needed.

## 6.2 Download the manifest

```bash
mkdir -p /root/metrics-server && cd /root/metrics-server
curl -fsSL https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.9.1/components.yaml -o 01-metrics-server-v0.9.1.yaml
```

## 6.3 Add the patch

Save [`configs/metrics-server/kustomization.yaml`](../configs/metrics-server/kustomization.yaml) as `/root/metrics-server/kustomization.yaml`, next to the manifest:

```yaml
resources:
  - 01-metrics-server-v0.9.1.yaml
patches:
  - target: { kind: Deployment, name: metrics-server, namespace: kube-system }
    patch: |-
      - op: add
        path: /spec/template/spec/containers/0/args/-
        value: --kubelet-insecure-tls
```

| Part | What it does |
|---|---|
| `resources` | Starts from the untouched official manifest |
| `target` | Picks the `metrics-server` Deployment in `kube-system` |
| `op: add`, `args/-` | Appends `--kubelet-insecure-tls` to the container's arguments |

## 6.4 Install

`-k` tells kubectl to build the folder with Kustomize (manifest plus patch) and apply the result:

```bash
kubectl apply -k /root/metrics-server
```

## 6.5 Check

The metrics API must report `Available`:

```bash
kubectl get apiservice v1beta1.metrics.k8s.io
```

Then ask for real numbers. The first result can take about a minute after install:

```bash
kubectl top nodes
```

Output (don't type this, it's what you should see):

```
NAME          CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
k8s-master1   432m         21%      2175Mi          65%
k8s-worker1   117m         5%       1971Mi          59%
```

`kubectl top pods -A` works the same way for pods.

To remove metrics-server:

```bash
kubectl delete -k /root/metrics-server
```

---

[Back to README](../README.md) | [Previous: local-path (storage)](05-local-path.md)

