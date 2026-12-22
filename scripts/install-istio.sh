#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

OS="$(detect_os)"
ARCH="$(detect_arch)"
mkdir -p "${BIN_DIR}"

if ! command -v istioctl >/dev/null 2>&1; then
  log "Downloading istioctl v${ISTIO_VERSION} (${OS}/${ARCH})..."
  TARBALL_URL="https://github.com/istio/istio/releases/download/${ISTIO_VERSION}/istioctl-${ISTIO_VERSION}-${OS}-${ARCH}.tar.gz"
  curl -fsSL "${TARBALL_URL}" | tar -xz -C "${BIN_DIR}"
  chmod +x "${BIN_DIR}/istioctl"
fi

ISTIOCTL_BIN="$(command -v istioctl)"
log "Using istioctl: ${ISTIOCTL_BIN} ($(${ISTIOCTL_BIN} version --remote=false 2>/dev/null || echo 'client'))"

log "Running Istio pre-installation cluster checks..."
"${ISTIOCTL_BIN}" x precheck || warn "Precheck reported warnings; continuing install."

log "Installing Istio control plane and NodePort Ingress Gateway..."
"${ISTIOCTL_BIN}" install -f "${REPO_ROOT}/manifests/istio/istio-operator.yaml" -y

log "Waiting for istiod and istio-ingressgateway deployments..."
kubectl -n istio-system wait --for=condition=available deployment/istiod --timeout=180s
kubectl -n istio-system wait --for=condition=available deployment/istio-ingressgateway --timeout=180s

# Sync TLS secret into istio-system (required by Istio Gateway credentialName).
bash "${REPO_ROOT}/scripts/generate-certs.sh" istio-system

ok "Istio control plane and Gateway are reachable on localhost:${ISTIO_HTTP_PORT} (HTTP) and localhost:${ISTIO_HTTPS_PORT} (HTTPS)."
