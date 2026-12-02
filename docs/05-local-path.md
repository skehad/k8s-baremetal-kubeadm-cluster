# local-path (storage)

[Back to README](../README.md) | [Previous: Traefik (ingress controller)](04-traefik.md) | [Next: metrics-server](06-metrics-server.md)

> **Master only**

**Why:** a `PersistentVolumeClaim` (PVC) asks for storage, and a StorageClass decides where it comes from. On a cloud, that's a cloud disk. A kubeadm cluster has no StorageClass at all, so every PVC stays `Pending`. Rancher's **local-path provisioner** fills the gap: it creates each volume as a folder on the node's own disk, under `/opt/local-path-provisioner`.

The trade-off: the data lives on **one node**. If that node dies, the data is gone, and a pod using it can only run on that node. That's fine for a lab, but not for production.

Source: [rancher/local-path-provisioner (GitHub)](https://github.com/rancher/local-path-provisioner). This cluster uses **v0.0.37**.

## 5.1 Install

Download the manifest, so the exact version stays on the master, and apply it:

```bash
cd /root
curl -fsSL https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.37/deploy/local-path-storage.yaml -o local-path-storage-v0.0.37.yaml
kubectl apply -f local-path-storage-v0.0.37.yaml
```

It creates the `local-path-storage` namespace, the provisioner pod and a StorageClass named `local-path`.

## 5.2 Make it the default StorageClass

The manifest doesn't mark `local-path` as the default. Without a default, every PVC must name `storageClassName: local-path` itself, and Helm charts that don't set it get stuck `Pending`. Mark it as the default:

```bash
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

## 5.3 Check

```bash
kubectl get pods -n local-path-storage
kubectl get storageclass
```

The `local-path-provisioner` pod is `Running`, and `local-path` shows `(default)`.

Output (don't type this, it's what you should see):

```
NAME                   PROVISIONER             RECLAIMPOLICY   VOLUMEBINDINGMODE      ALLOWVOLUMEEXPANSION   AGE
local-path (default)   rancher.io/local-path   Delete          WaitForFirstConsumer   false                  13d
```

| Column | Meaning |
|---|---|
| `RECLAIMPOLICY: Delete` | Deleting the PVC also deletes its folder on the node |
| `VOLUMEBINDINGMODE: WaitForFirstConsumer` | The volume is only created once a pod uses the PVC, on the node where that pod runs |

## 5.4 Test with a PVC

One file holds a 1Gi PVC and a busybox pod that writes a file into it: [`configs/local-path/pvc-test.yaml`](../configs/local-path/pvc-test.yaml).

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: pvc-test
spec:
  accessModes:
    - ReadWriteOnce
  storageClassName: local-path
  resources:
    requests:
      storage: 1Gi
---
apiVersion: v1
kind: Pod
metadata:
  name: pvc-test
spec:
  containers:
    - name: writer
      image: busybox:1.36
      command: ["sh", "-c", "echo hello-from-local-path > /data/test.txt && sleep 3600"]
      volumeMounts:
        - name: data
          mountPath: /data
  volumes:
    - name: data
      persistentVolumeClaim:
        claimName: pvc-test
```

Apply it:

```bash
kubectl apply -f pvc-test.yaml
```

**Check:** the PVC goes from `Pending` to `Bound` as soon as the pod starts, and the pod is `Running`:

```bash
kubectl get pvc pvc-test
kubectl get pod pvc-test -o wide
```

Read the file back through the pod:

```bash
kubectl exec pvc-test -- cat /data/test.txt
```

Output (don't type this, it's what you should see):

```
hello-from-local-path
```

The same file sits on the disk of the node in the pod's `NODE` column. On that node:

```bash
ls /opt/local-path-provisioner/
```

There's one folder per volume, named `pvc-<id>_default_pvc-test`, with `test.txt` inside.

Clean up (this also deletes the folder on the node, because of `Delete`):

```bash
kubectl delete -f pvc-test.yaml
```

To remove local-path:

```bash
kubectl delete -f local-path-storage-v0.0.37.yaml
```

---

[Back to README](../README.md) | [Previous: Traefik (ingress controller)](04-traefik.md) | [Next: metrics-server](06-metrics-server.md)

