#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd docker
require_cmd kind
require_cmd kubectl

RECREATE="${RECREATE:-false}"

if kind get clusters | grep -qx "${CLUSTER_NAME}"; then
  if [[ "${RECREATE}" == "true" ]]; then
    warn "RECREATE=true set; deleting existing cluster '${CLUSTER_NAME}'..."
    kind delete cluster --name "${CLUSTER_NAME}"
  else
    ok "Kind cluster '${CLUSTER_NAME}' already exists (set RECREATE=true to rebuild)."
    kubectl config use-context "${KUBE_CONTEXT}" >/dev/null
    exit 0
  fi
fi

log "Creating Kind cluster '${CLUSTER_NAME}' with isolated port mappings..."
kind create cluster \
  --name "${CLUSTER_NAME}" \
  --config "${REPO_ROOT}/kind-config.yaml" \
  --wait 120s

kubectl cluster-info --context "${KUBE_CONTEXT}"
ok "Kind cluster '${CLUSTER_NAME}' is ready."
