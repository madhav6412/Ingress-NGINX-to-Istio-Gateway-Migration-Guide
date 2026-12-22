#!/usr/bin/env bash
# Shared constants and helpers sourced by all lifecycle scripts.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN_DIR="${REPO_ROOT}/.bin"
export CERTS_DIR="${REPO_ROOT}/.certs"
export PATH="${BIN_DIR}:${PATH}"

CLUSTER_NAME="${CLUSTER_NAME:-ingress-istio-migration}"
export KUBE_CONTEXT="kind-${CLUSTER_NAME}"

# Pinned tool & manifest versions (override via environment variables if needed).
export KIND_VERSION="${KIND_VERSION:-v0.33.0}"
export INGRESS_NGINX_VERSION="${INGRESS_NGINX_VERSION:-controller-v1.15.1}"
export ISTIO_VERSION="${ISTIO_VERSION:-1.32.1}"
export GATEWAY_API_VERSION="${GATEWAY_API_VERSION:-v1.7.0}"

# Host ports mapped in kind-config.yaml
export NGINX_HTTP_PORT="${NGINX_HTTP_PORT:-8080}"
export NGINX_HTTPS_PORT="${NGINX_HTTPS_PORT:-8443}"
export ISTIO_HTTP_PORT="${ISTIO_HTTP_PORT:-8081}"
export ISTIO_HTTPS_PORT="${ISTIO_HTTPS_PORT:-8444}"
export GW_API_HTTP_PORT="${GW_API_HTTP_PORT:-8082}"

log() {
  printf '\033[1;34m[INFO]\033[0m %s\n' "$*"
}

ok() {
  printf '\033[1;32m[ OK ]\033[0m %s\n' "$*"
}

warn() {
  printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2
}

die() {
  printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  local cmd="$1"
  command -v "${cmd}" >/dev/null 2>&1 || die "Required command '${cmd}' is not installed. Run 'make tools' or install it manually."
}

detect_os() {
  uname -s | tr '[:upper:]' '[:lower:]'
}

detect_arch() {
  local machine
  machine="$(uname -m)"
  case "${machine}" in
    x86_64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *) die "Unsupported architecture: ${machine}" ;;
  esac
}

wait_for_http() {
  local label="$1"
  local url="$2"
  local host="$3"
  local expected_status="${4:-200}"
  local max_attempts="${5:-30}"
  local status=""

  log "Waiting for ${label} (${host} -> HTTP ${expected_status})..."
  for _ in $(seq 1 "${max_attempts}"); do
    status="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${host}" --max-time 3 "${url}" 2>/dev/null || true)"
    if [[ "${status}" == "${expected_status}" ]]; then
      ok "${label} is ready (HTTP ${status})."
      return 0
    fi
    sleep 2
  done

  die "Timed out waiting for ${label} (${host} at ${url}); last status: ${status:-000}"
}
