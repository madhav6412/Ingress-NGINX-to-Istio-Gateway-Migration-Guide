#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

OS="$(detect_os)"
ARCH="$(detect_arch)"
mkdir -p "${BIN_DIR}"

install_kind() {
  if command -v kind >/dev/null 2>&1; then
    ok "kind already installed ($(kind version))"
    return
  fi
  log "Installing kind ${KIND_VERSION} (${OS}/${ARCH}) into ${BIN_DIR}..."
  curl -fsSL "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-${OS}-${ARCH}" -o "${BIN_DIR}/kind"
  chmod +x "${BIN_DIR}/kind"
  ok "Installed kind ${KIND_VERSION}"
}

install_kubectl() {
  if command -v kubectl >/dev/null 2>&1; then
    ok "kubectl already installed ($(kubectl version --client --output=json 2>/dev/null | jq -r '.clientVersion.gitVersion' || echo 'present'))"
    return
  fi
  local stable
  stable="$(curl -fsSL https://dl.k8s.io/release/stable.txt)"
  log "Installing kubectl ${stable} (${OS}/${ARCH}) into ${BIN_DIR}..."
  curl -fsSL "https://dl.k8s.io/release/${stable}/bin/${OS}/${ARCH}/kubectl" -o "${BIN_DIR}/kubectl"
  chmod +x "${BIN_DIR}/kubectl"
  ok "Installed kubectl ${stable}"
}

install_istioctl() {
  if [[ -x "${BIN_DIR}/istioctl" ]] || command -v istioctl >/dev/null 2>&1; then
    ok "istioctl already installed"
    return
  fi
  log "Installing istioctl ${ISTIO_VERSION} (${OS}/${ARCH}) into ${BIN_DIR}..."
  local url="https://github.com/istio/istio/releases/download/${ISTIO_VERSION}/istioctl-${ISTIO_VERSION}-${OS}-${ARCH}.tar.gz"
  curl -fsSL "${url}" | tar -xz -C "${BIN_DIR}"
  chmod +x "${BIN_DIR}/istioctl"
  ok "Installed istioctl ${ISTIO_VERSION}"
}

require_cmd curl
require_cmd tar
require_cmd jq

install_kind
install_kubectl
install_istioctl

log "Tooling ready in ${BIN_DIR}. Export PATH=\"${BIN_DIR}:\$PATH\" to use them directly."
