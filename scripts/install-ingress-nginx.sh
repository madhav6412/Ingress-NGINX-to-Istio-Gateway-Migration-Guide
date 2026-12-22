#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

MANIFEST_URL="https://raw.githubusercontent.com/kubernetes/ingress-nginx/${INGRESS_NGINX_VERSION}/deploy/static/provider/kind/deploy.yaml"

log "Installing pinned Ingress-NGINX (${INGRESS_NGINX_VERSION})..."
warn "Note: community kubernetes/ingress-nginx reached EOL in March 2026; installed here strictly as the migration baseline."
kubectl apply -f "${MANIFEST_URL}"

log "Pinning ingress-nginx-controller Service to NodePort 30080 (HTTP) / 30443 (HTTPS)..."
kubectl -n ingress-nginx patch service ingress-nginx-controller \
  --type='merge' \
  -p '{
    "spec": {
      "type": "NodePort",
      "ports": [
        {"name": "http", "port": 80, "protocol": "TCP", "targetPort": "http", "nodePort": 30080},
        {"name": "https", "port": 443, "protocol": "TCP", "targetPort": "https", "nodePort": 30443}
      ]
    }
  }'

log "Waiting for Ingress-NGINX controller pod to become Ready..."
kubectl wait --namespace ingress-nginx \
  --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller \
  --timeout=180s

# Give admission webhook a moment to register endpoints in Kind.
kubectl -n ingress-nginx wait --for=condition=available deployment/ingress-nginx-controller --timeout=60s

ok "Ingress-NGINX baseline controller is reachable on localhost:${NGINX_HTTP_PORT} (HTTP) and localhost:${NGINX_HTTPS_PORT} (HTTPS)."
