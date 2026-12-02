#!/bin/sh
# Install or upgrade Traefik with the pinned chart version and values.yaml.
helm repo add traefik https://traefik.github.io/charts 2>/dev/null; helm repo update traefik
helm upgrade --install traefik traefik/traefik -n traefik --create-namespace --version 42.4.1 -f /root/traefik/values.yaml
