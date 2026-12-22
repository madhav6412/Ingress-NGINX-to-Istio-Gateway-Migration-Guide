#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

log "Rolling back mesh policies to PERMISSIVE coexistence mode..."
kubectl delete --ignore-not-found=true -f "${REPO_ROOT}/manifests/istio/authorization-policy-strict.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/istio/peer-authentication-permissive.yaml"

log "Reinstalling Ingress-NGINX baseline controller..."
bash "${REPO_ROOT}/scripts/install-ingress-nginx.sh"

log "Reapplying baseline Ingress resources..."
kubectl apply -f "${REPO_ROOT}/manifests/ingress/ingress.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/ingress/ingress-echo.yaml"

wait_for_http "Ingress-NGINX httpbin route (post-rollback)" "http://127.0.0.1:${NGINX_HTTP_PORT}/get" "app.local" "200" 30

ok "Rollback complete. Both Ingress-NGINX and Istio Gateway are serving traffic."
log "Run 'make validate' to verify parity across both controllers."
