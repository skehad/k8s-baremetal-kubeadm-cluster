# Traefik (ingress controller)

[Back to README](../README.md) | [Previous: MetalLB (load balancer)](03-metallb.md) | [Next: local-path (storage)](05-local-path.md)

> **Master only**

**Why:** MetalLB gives one IP to one Service. An **ingress controller** sits behind a single MetalLB IP and routes HTTP requests to many apps by path or hostname (for example `/` to a frontend and `/api` to an API). Traefik reads standard Kubernetes `Ingress` objects and does that routing.

This cluster uses **Traefik v3.7.19** (Helm chart **42.4.1**), installed with **Helm v4.3.2**, at the fixed IP **192.168.122.100**.

## 4.1 Install Helm

Helm is the package manager for Kubernetes. Traefik is installed from its Helm chart.

Download the release and its checksum, and verify it before installing:

```bash
cd /tmp
curl -fsSLO https://get.helm.sh/helm-v4.3.2-linux-amd64.tar.gz
curl -fsSLO https://get.helm.sh/helm-v4.3.2-linux-amd64.tar.gz.sha256sum
sha256sum -c helm-v4.3.2-linux-amd64.tar.gz.sha256sum
```

Output (don't type this, it's what you should see):

```
helm-v4.3.2-linux-amd64.tar.gz: OK
```

Unpack it and put the binary on the PATH:

```bash
tar -xzf helm-v4.3.2-linux-amd64.tar.gz
install -m 0755 linux-amd64/helm /usr/local/bin/helm
```

**Check:**

```bash
helm version --short
```

Output (don't type this, it's what you should see):

```
v4.3.2+g8346aaa
```

## 4.2 Helm values

All Traefik settings live in one file, [`configs/traefik/values.yaml`](../configs/traefik/values.yaml). Save it as `/root/traefik/values.yaml` on the master.

```yaml
ingressClass:
  enabled: true
  name: traefik
  isDefaultClass: false      # Ingress manifests name it explicitly: ingressClassName: traefik

providers:
  kubernetesIngress:
    enabled: true            # serve standard networking.k8s.io/v1 Ingress objects

service:
  spec:
    type: LoadBalancer       # chart 42.x: the type lives under service.spec
  annotations:
    # Pin the address from the MetalLB pool so the URL never changes.
    metallb.io/loadBalancerIPs: 192.168.122.100

ports:
  web:
    exposedPort: 80
  websecure:
    exposedPort: 443

resources:
  requests: { cpu: 50m, memory: 64Mi }
  limits:   { cpu: 500m, memory: 256Mi }
```

| Setting | What it does |
|---|---|
| `ingressClass` | Creates the `traefik` IngressClass. It's not the default, so every Ingress must say `ingressClassName: traefik` |
| `providers.kubernetesIngress` | Traefik serves normal Kubernetes `Ingress` objects |
| `service.spec.type: LoadBalancer` | MetalLB gives Traefik an external IP |
| `metallb.io/loadBalancerIPs` | Pins that IP to 192.168.122.100, so the URL never changes between reinstalls |
| `ports` | HTTP on 80, HTTPS on 443 |
| `resources` | Small requests and limits, sized for a lab node |

## 4.3 Install with Helm

The install command lives in a script, so a reinstall or upgrade uses exactly the same chart version and values: [`configs/traefik/install.sh`](../configs/traefik/install.sh). Save it as `/root/traefik/install.sh`.

```bash
#!/bin/sh
# Install or upgrade Traefik with the pinned chart version and values.yaml.
helm repo add traefik https://traefik.github.io/charts 2>/dev/null; helm repo update traefik
helm upgrade --install traefik traefik/traefik -n traefik --create-namespace --version 42.4.1 -f /root/traefik/values.yaml
```

| Part | What it does |
|---|---|
| `helm repo add` / `update` | Adds Traefik's chart repo and refreshes it |
| `upgrade --install` | Installs the first time, upgrades every time after |
| `-n traefik --create-namespace` | Puts Traefik in its own `traefik` namespace |
| `--version 42.4.1` | Pins the chart, so a rerun never pulls a newer Traefik by surprise |
| `-f values.yaml` | Applies the settings from 4.2 |

Run it:

```bash
chmod +x /root/traefik/install.sh
/root/traefik/install.sh
```

## 4.4 Check

```bash
helm list -n traefik
```

Output (don't type this, it's what you should see):

```
NAME   	NAMESPACE	REVISION	UPDATED                                	STATUS  	CHART         	APP VERSION
traefik	traefik  	1       	2026-11-19 12:59:27.173335998 +0000 UTC	deployed	traefik-42.4.1	v3.7.19
```

```bash
kubectl get pods,svc -n traefik
```

The `traefik` pod is `Running`, and the Service has `EXTERNAL-IP` **192.168.122.100**:

```
NAME      TYPE           CLUSTER-IP       EXTERNAL-IP       PORT(S)                      AGE
traefik   LoadBalancer   10.107.243.189   192.168.122.100   80:30470/TCP,443:32485/TCP   13d
```

```bash
kubectl get ingressclass
```

Output (don't type this, it's what you should see):

```
NAME      CONTROLLER                      PARAMETERS   AGE
traefik   traefik.io/ingress-controller   <none>       13d
```

Open `http://192.168.122.100` in a browser on the host PC. On a fresh install with no Ingress yet, Traefik answers **"404 page not found"**. That's expected: it proves Traefik is reachable and simply has no routes yet. Once an app adds an Ingress with `ingressClassName: traefik`, the same address shows that app.

## 4.5 Test with an nginx Ingress

There are two test files. Each one is complete on its own (nginx Deployment, `ClusterIP` Service and `Ingress`), so one `kubectl apply` is enough. Save them in `/root/traefik`.

| File | Reach it at | Needs |
|---|---|---|
| [`configs/traefik/ingress-test-host.yaml`](../configs/traefik/ingress-test-host.yaml) | `http://nginx.k8s.test` | A hosts file entry on your PC (or `curl`) |
| [`configs/traefik/ingress-test-ip.yaml`](../configs/traefik/ingress-test-ip.yaml) | `http://192.168.122.100` | Nothing, but no other Ingress may serve `/` without a host |

In both, the Service is `ClusterIP`, not `LoadBalancer`: the app gets no IP of its own, and all traffic comes in through Traefik on 192.168.122.100.

### Test by hostname

`ingress-test-host.yaml` routes the hostname **`nginx.k8s.test`** to nginx. The `.test` domain is reserved for testing, so the name can never clash with a real website.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ingress-test-host
spec:
  replicas: 1
  selector:
    matchLabels:
      app: ingress-test-host
  template:
    metadata:
      labels:
        app: ingress-test-host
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
  name: ingress-test-host
spec:
  type: ClusterIP            # internal only, Traefik is the way in
  selector:
    app: ingress-test-host
  ports:
    - port: 80
      targetPort: 80
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ingress-test-host
spec:
  ingressClassName: traefik
  rules:
    - host: nginx.k8s.test
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ingress-test-host
                port:
                  number: 80
```

Apply it:

```bash
kubectl apply -f ingress-test-host.yaml
```

**Check:** the Ingress shows the host and Traefik's address.

```bash
kubectl get ingress ingress-test-host
```

Then reach it with Option A or Option B.

### Option A: map the hostname on your PC

Your PC has to know that `nginx.k8s.test` means 192.168.122.100. Add this line to the hosts file:

```
192.168.122.100  nginx.k8s.test
```

| PC | Hosts file | How to edit |
|---|---|---|
| Windows | `C:\Windows\System32\drivers\etc\hosts` | Open Notepad **as administrator**, then open the file |
| Linux / macOS | `/etc/hosts` | `sudo nano /etc/hosts` |

Then open **`http://nginx.k8s.test`** in a browser. You should see the **"Welcome to nginx!"** page.

### Option B: can't edit the hosts file? Send the hostname yourself

On a work laptop without admin rights, `curl` can send the hostname in the request, with no hosts file change. Run it from the master or any PC that reaches 192.168.122.100:

```bash
curl -s -H "Host: nginx.k8s.test" http://192.168.122.100 | grep title
```

Output (don't type this, it's what you should see):

```
<title>Welcome to nginx!</title>
```

Clean up:

```bash
kubectl delete -f ingress-test-host.yaml
```

### Test by IP

`ingress-test-ip.yaml` has the same Deployment and Service (named `ingress-test-ip`). The only difference is the Ingress: it has **no `host`**, so Traefik sends every request on the IP to nginx, and no hosts file is needed.

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: ingress-test-ip
spec:
  ingressClassName: traefik
  rules:
    - http:                  # no host: matches any request to the IP
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: ingress-test-ip
                port:
                  number: 80
```

> Only use this on a cluster where no other Ingress already serves `/` without a host. Two catch-all Ingresses on the same IP clash, and Traefik picks just one of them.

Apply it:

```bash
kubectl apply -f ingress-test-ip.yaml
```

Then open **`http://192.168.122.100`** in a browser. You should see the **"Welcome to nginx!"** page.

Clean up:

```bash
kubectl delete -f ingress-test-ip.yaml
```

To remove Traefik:

```bash
helm uninstall traefik -n traefik
```

---

[Back to README](../README.md) | [Previous: MetalLB (load balancer)](03-metallb.md) | [Next: local-path (storage)](05-local-path.md)

