#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd openssl
require_cmd kubectl

mkdir -p "${CERTS_DIR}"

CA_KEY="${CERTS_DIR}/ca.key"
CA_CERT="${CERTS_DIR}/ca.crt"
TLS_KEY="${CERTS_DIR}/lab.key"
TLS_CSR="${CERTS_DIR}/lab.csr"
TLS_CERT="${CERTS_DIR}/lab.crt"
EXT_FILE="${CERTS_DIR}/lab.ext"

if [[ ! -f "${CA_CERT}" || ! -f "${TLS_CERT}" ]]; then
  log "Generating local CA and SAN TLS certificate for migration hosts..."
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 30 \
    -subj "/CN=ingress-istio-migration-ca" \
    -keyout "${CA_KEY}" \
    -out "${CA_CERT}" >/dev/null 2>&1

  cat >"${EXT_FILE}" <<EOF
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=@alt_names

[alt_names]
DNS.1=app.local
DNS.2=app.istio.local
DNS.3=echo.local
DNS.4=echo.istio.local
DNS.5=app.gw.local
DNS.6=localhost
IP.1=127.0.0.1
EOF

  openssl req -newkey rsa:2048 -nodes \
    -subj "/CN=app.local" \
    -keyout "${TLS_KEY}" \
    -out "${TLS_CSR}" >/dev/null 2>&1

  openssl x509 -req -sha256 -days 30 \
    -in "${TLS_CSR}" \
    -CA "${CA_CERT}" \
    -CAkey "${CA_KEY}" \
    -CAcreateserial \
    -extfile "${EXT_FILE}" \
    -out "${TLS_CERT}" >/dev/null 2>&1
  ok "Generated TLS assets under ${CERTS_DIR}"
else
  ok "Reusing existing TLS assets under ${CERTS_DIR}"
fi

# Apply TLS secret in target namespace(s) passed as arguments (default: apps).
if [[ "$#" -eq 0 ]]; then
  set -- apps
fi

for ns in "$@"; do
  kubectl get namespace "${ns}" >/dev/null 2>&1 || kubectl create namespace "${ns}"
  log "Applying TLS secret 'lab-tls' to namespace '${ns}'..."
  kubectl -n "${ns}" create secret tls lab-tls \
    --cert="${TLS_CERT}" \
    --key="${TLS_KEY}" \
    --dry-run=client -o yaml | kubectl apply -f -
done

ok "TLS secret 'lab-tls' synced."
