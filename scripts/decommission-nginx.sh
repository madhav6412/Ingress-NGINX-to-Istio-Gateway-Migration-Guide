#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

AUTO_YES="${YES:-false}"
if [[ "${1:-}" == "--yes" || "${1:-}" == "-y" ]]; then
  AUTO_YES="true"
fi

MANIFEST_URL="https://raw.githubusercontent.com/kubernetes/ingress-nginx/${INGRESS_NGINX_VERSION}/deploy/static/provider/kind/deploy.yaml"

log "Phase 5 pre-flight: validating Istio Gateway before decommissioning Ingress-NGINX..."
bash "${REPO_ROOT}/tests/validate.sh" istio

if [[ "${AUTO_YES}" != "true" && -t 0 ]]; then
  read -r -p "Proceed with locking down mTLS (STRICT) and removing Ingress-NGINX? [y/N] " reply
  if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
    warn "Decommission aborted by user."
    exit 0
  fi
fi

log "Removing legacy Ingress resources..."
kubectl delete --ignore-not-found=true -f "${REPO_ROOT}/manifests/ingress/ingress.yaml"
kubectl delete --ignore-not-found=true -f "${REPO_ROOT}/manifests/ingress/ingress-echo.yaml"

log "Promoting PeerAuthentication in 'apps' from PERMISSIVE to STRICT mTLS..."
kubectl apply -f "${REPO_ROOT}/manifests/istio/peer-authentication-strict.yaml"

log "Applying least-privilege AuthorizationPolicy (allow only istio-ingressgateway)..."
kubectl apply -f "${REPO_ROOT}/manifests/istio/authorization-policy-strict.yaml"

log "Uninstalling Ingress-NGINX controller and cluster-scoped resources..."
kubectl delete --ignore-not-found=true -f "${MANIFEST_URL}"

if kubectl get namespace ingress-nginx >/dev/null 2>&1; then
  kubectl wait --for=delete namespace/ingress-nginx --timeout=120s || true
fi

ok "Ingress-NGINX decommissioned and mesh locked down to STRICT mTLS."
log "Run 'make validate-post-migration' to confirm traffic remains healthy without NGINX."
