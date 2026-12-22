#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

CRD_URL="https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"

if ! kubectl get crd gateways.gateway.networking.k8s.io >/dev/null 2>&1; then
  log "Installing Kubernetes Gateway API CRDs (${GATEWAY_API_VERSION})..."
  kubectl apply -f "${CRD_URL}"
else
  ok "Gateway API CRDs already installed."
fi

log "Applying portable Gateway API Gateway and HTTPRoute manifests..."
kubectl apply -f "${REPO_ROOT}/manifests/gateway-api/gateway.yaml"

log "Waiting for Istio to reconcile k8s-gateway-istio Service..."
for _ in $(seq 1 30); do
  if kubectl -n istio-ingress get service k8s-gateway-istio >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

kubectl -n istio-ingress wait --for=condition=available deployment/k8s-gateway-istio --timeout=120s

log "Pinning k8s-gateway-istio Service to NodePort 32080..."
kubectl -n istio-ingress patch service k8s-gateway-istio \
  --type='merge' \
  -p '{
    "spec": {
      "type": "NodePort",
      "ports": [
        {"name": "status-port", "port": 15021, "protocol": "TCP", "targetPort": 15021},
        {"name": "http", "port": 80, "protocol": "TCP", "targetPort": 80, "nodePort": 32080}
      ]
    }
  }'

kubectl apply -f "${REPO_ROOT}/manifests/gateway-api/httproute.yaml"
kubectl -n istio-ingress wait --for=condition=Programmed gateway/k8s-gateway --timeout=120s

wait_for_http "Gateway API HTTPRoute" "http://127.0.0.1:${GW_API_HTTP_PORT}/get" "app.gw.local" "200" 30

ok "Gateway API HTTPRoute is live at localhost:${GW_API_HTTP_PORT} (Host: app.gw.local)."
