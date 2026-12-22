#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

log "Phase 1: Deploying shared workloads in namespace 'apps'..."
kubectl apply -f "${REPO_ROOT}/manifests/app/namespace.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/app/httpbin.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/app/echo.yaml"

# TLS secret lives in 'apps' for Ingress-NGINX.
bash "${REPO_ROOT}/scripts/generate-certs.sh" apps

log "Waiting for workload deployments to become available..."
kubectl -n apps wait --for=condition=available deployment/httpbin --timeout=120s
kubectl -n apps wait --for=condition=available deployment/echo-v1 --timeout=120s
kubectl -n apps wait --for=condition=available deployment/echo-v2 --timeout=120s

log "Applying baseline Ingress-NGINX routing rules..."
kubectl apply -f "${REPO_ROOT}/manifests/ingress/ingress.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/ingress/ingress-echo.yaml"

wait_for_http "Ingress-NGINX httpbin route" "http://127.0.0.1:${NGINX_HTTP_PORT}/get" "app.local" "200" 30
wait_for_http "Ingress-NGINX echo route" "http://127.0.0.1:${NGINX_HTTP_PORT}/" "echo.local" "200" 30

ok "Phase 1 baseline deployed. Run 'make validate-baseline' to verify Ingress-NGINX routing."
