#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

log "Phase 2: Applying PERMISSIVE mTLS so Ingress-NGINX plaintext and Istio mTLS coexist..."
kubectl apply -f "${REPO_ROOT}/manifests/istio/peer-authentication-permissive.yaml"

log "Performing rolling restart of 'apps' deployments to inject Envoy sidecars..."
kubectl -n apps rollout restart deployment/httpbin deployment/echo-v1 deployment/echo-v2
kubectl -n apps rollout status deployment/httpbin --timeout=120s
kubectl -n apps rollout status deployment/echo-v1 --timeout=120s
kubectl -n apps rollout status deployment/echo-v2 --timeout=120s

log "Applying Istio Gateway, DestinationRules, and VirtualServices..."
kubectl apply -f "${REPO_ROOT}/manifests/istio/destinationrule.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/istio/gateway.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/istio/virtualservice-httpbin.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/istio/virtualservice-echo.yaml"

# Quick configuration sanity check if istioctl is available.
if command -v istioctl >/dev/null 2>&1; then
  log "Running 'istioctl analyze -n apps'..."
  istioctl analyze -n apps || warn "istioctl analyze reported findings (review above)."
fi

wait_for_http "Istio Gateway httpbin route" "http://127.0.0.1:${ISTIO_HTTP_PORT}/get" "app.istio.local" "200" 30
wait_for_http "Istio Gateway echo route" "http://127.0.0.1:${ISTIO_HTTP_PORT}/" "echo.istio.local" "200" 30

ok "Phase 2 complete: Istio Gateway routes are live alongside Ingress-NGINX."
