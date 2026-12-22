#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=../scripts/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common.sh"

require_cmd curl
require_cmd jq

MODE="${1:-all}"
CA_CERT="${CERTS_DIR}/ca.crt"
PASSED=0
FAILED=0

record_pass() {
  PASSED=$((PASSED + 1))
  ok "$1"
}

record_fail() {
  FAILED=$((FAILED + 1))
  printf '\033[1;31m[FAIL]\033[0m %s\n' "$1" >&2
}

get_header() {
  local headers_file="$1"
  local name="$2"
  tr -d '\r' <"${headers_file}" | awk -F':' -v k="$(echo "${name}" | tr '[:upper:]' '[:lower:]')" '
    {
      hk = tolower($1)
      gsub(/^[ \t]+|[ \t]+$/, "", hk)
      if (hk == k) {
        sub(/^[^:]+:[ \t]*/, "")
        print
        exit
      }
    }'
}

http_probe() {
  local name="$1"
  local url="$2"
  local host="$3"
  local expected_status="$4"
  local expected_server_regex="${5:-}"
  local extra_args=("${@:6}")

  local hdr body status server
  hdr="$(mktemp)"
  body="$(mktemp)"

  status="$(curl -sS -o "${body}" -D "${hdr}" -w '%{http_code}' -H "Host: ${host}" "${extra_args[@]}" "${url}" 2>/dev/null || true)"
  status="${status:-000}"
  server="$(get_header "${hdr}" "server")"
  LAST_BODY="$(cat "${body}")"
  LAST_HEADERS="$(cat "${hdr}")"
  rm -f "${hdr}" "${body}"

  if [[ "${status}" != "${expected_status}" ]]; then
    record_fail "${name}: expected HTTP ${expected_status}, got ${status} (server='${server:-none}')"
    return 1
  fi

  if [[ -n "${expected_server_regex}" && ! "${server}" =~ ${expected_server_regex} ]]; then
    record_fail "${name}: expected Server matching '${expected_server_regex}', got '${server:-none}'"
    return 1
  fi

  record_pass "${name} (HTTP ${status}, Server: ${server:-omitted})"
  return 0
}

LAST_BODY=""
LAST_HEADERS=""

validate_baseline() {
  log "--- Validating Baseline: Ingress-NGINX (localhost:${NGINX_HTTP_PORT} / :${NGINX_HTTPS_PORT}) ---"
  # Note: ingress-nginx controller-v1.15.1 omits the Server header by default
  # (hardened config), whereas older versions emit "Server: nginx".
  local nginx_server_re='^(nginx.*)?$'

  http_probe "NGINX HTTP GET /get" "http://127.0.0.1:${NGINX_HTTP_PORT}/get" "app.local" "200" "${nginx_server_re}" || true
  if echo "${LAST_BODY}" | jq -e '.url' >/dev/null 2>&1; then
    record_pass "NGINX JSON body contains valid /get payload"
  else
    record_fail "NGINX /get did not return valid JSON payload"
  fi

  http_probe "NGINX path rewrite /api/get -> /get" "http://127.0.0.1:${NGINX_HTTP_PORT}/api/get" "app.local" "200" "${nginx_server_re}" || true
  if echo "${LAST_BODY}" | jq -e '.url | test("/get$")' >/dev/null 2>&1; then
    record_pass "NGINX rewrite stripped /api prefix cleanly"
  else
    record_fail "NGINX rewrite failed (body url: $(echo "${LAST_BODY}" | jq -r '.url // "invalid"' 2>/dev/null || echo 'unparseable'))"
  fi

  http_probe "NGINX echo backend" "http://127.0.0.1:${NGINX_HTTP_PORT}/" "echo.local" "200" "${nginx_server_re}" || true
  if [[ "${LAST_BODY}" =~ echo-v[12] ]]; then
    record_pass "NGINX routed echo.local to ${LAST_BODY}"
  else
    record_fail "NGINX echo.local returned unexpected body: ${LAST_BODY}"
  fi

  http_probe "NGINX negative test (unknown Host -> 404)" "http://127.0.0.1:${NGINX_HTTP_PORT}/get" "unknown.local" "404" "${nginx_server_re}" || true

  if [[ -f "${CA_CERT}" ]]; then
    http_probe "NGINX HTTPS TLS termination (app.local)" \
      "https://app.local:${NGINX_HTTPS_PORT}/get" \
      "app.local" \
      "200" \
      "${nginx_server_re}" \
      --cacert "${CA_CERT}" \
      --resolve "app.local:${NGINX_HTTPS_PORT}:127.0.0.1" || true
  else
    warn "Skipping TLS check: ${CA_CERT} not found."
  fi
}

validate_istio() {
  log "--- Validating Target: Istio Gateway (localhost:${ISTIO_HTTP_PORT} / :${ISTIO_HTTPS_PORT}) ---"

  http_probe "Istio HTTP GET /get" "http://127.0.0.1:${ISTIO_HTTP_PORT}/get" "app.istio.local" "200" "istio-envoy" || true
  local hdr_file
  hdr_file="$(mktemp)"
  printf '%s' "${LAST_HEADERS}" >"${hdr_file}"
  local edge_hdr
  edge_hdr="$(get_header "${hdr_file}" "x-edge-controller")"
  rm -f "${hdr_file}"
  if [[ "${edge_hdr}" == "istio-gateway" ]]; then
    record_pass "Istio injected response header x-edge-controller: istio-gateway"
  else
    record_fail "Istio missing expected response header x-edge-controller (got '${edge_hdr:-none}')"
  fi

  http_probe "Istio request header injection (/headers)" "http://127.0.0.1:${ISTIO_HTTP_PORT}/headers" "app.istio.local" "200" "istio-envoy" || true
  if echo "${LAST_BODY}" | jq -e '.headers["X-Migrated-From"] | if type == "array" then index("ingress-nginx") != null else . == "ingress-nginx" end' >/dev/null 2>&1; then
    record_pass "Istio injected request header X-Migrated-From: ingress-nginx"
  else
    record_fail "Istio failed to inject X-Migrated-From header"
  fi

  http_probe "Istio path rewrite /api/get -> /get" "http://127.0.0.1:${ISTIO_HTTP_PORT}/api/get" "app.istio.local" "200" "istio-envoy" || true
  if echo "${LAST_BODY}" | jq -e '.url | test("/get$")' >/dev/null 2>&1; then
    record_pass "Istio rewrite stripped /api prefix cleanly"
  else
    record_fail "Istio rewrite failed (body url: $(echo "${LAST_BODY}" | jq -r '.url // "invalid"' 2>/dev/null || echo 'unparseable'))"
  fi

  http_probe "Istio cutover host parity (Host: app.local)" "http://127.0.0.1:${ISTIO_HTTP_PORT}/get" "app.local" "200" "istio-envoy" || true
  http_probe "Istio negative test (unknown Host -> 404)" "http://127.0.0.1:${ISTIO_HTTP_PORT}/get" "unknown.local" "404" "istio-envoy" || true

  if [[ -f "${CA_CERT}" ]]; then
    http_probe "Istio HTTPS TLS termination (app.istio.local)" \
      "https://app.istio.local:${ISTIO_HTTPS_PORT}/get" \
      "app.istio.local" \
      "200" \
      "istio-envoy" \
      --cacert "${CA_CERT}" \
      --resolve "app.istio.local:${ISTIO_HTTPS_PORT}:127.0.0.1" || true
  else
    warn "Skipping TLS check: ${CA_CERT} not found."
  fi
}

validate_canary() {
  local samples="${CANARY_SAMPLES:-40}"
  local v1=0 v2=0 other=0 body
  log "--- Validating Canary Distribution (${samples} requests to echo.istio.local) ---"
  for _ in $(seq 1 "${samples}"); do
    body="$(curl -fsS -H "Host: echo.istio.local" "http://127.0.0.1:${ISTIO_HTTP_PORT}/" 2>/dev/null | tr -d '[:space:]' || echo "error")"
    case "${body}" in
      echo-v1) v1=$((v1 + 1)) ;;
      echo-v2) v2=$((v2 + 1)) ;;
      *) other=$((other + 1)) ;;
    esac
  done
  log "Distribution: echo-v1=${v1}/${samples}, echo-v2=${v2}/${samples}, errors=${other}/${samples}"
  if (( other == 0 && v1 + v2 == samples )); then
    record_pass "Canary probe completed with zero errors (v1=${v1}, v2=${v2})"
  else
    record_fail "Canary probe encountered ${other} error responses"
  fi
}

validate_gateway_api() {
  log "--- Validating Optional Kubernetes Gateway API (localhost:${GW_API_HTTP_PORT}) ---"
  http_probe "Gateway API HTTP GET /get" "http://127.0.0.1:${GW_API_HTTP_PORT}/get" "app.gw.local" "200" "istio-envoy" || true
  http_probe "Gateway API URLRewrite /api/get -> /get" "http://127.0.0.1:${GW_API_HTTP_PORT}/api/get" "app.gw.local" "200" "istio-envoy" || true
  if echo "${LAST_BODY}" | jq -e '.url | test("/get$")' >/dev/null 2>&1; then
    record_pass "Gateway API URLRewrite stripped /api prefix cleanly"
  else
    record_fail "Gateway API URLRewrite failed"
  fi
}

validate_post_migration() {
  log "--- Validating Post-Migration State (NGINX Removed, STRICT mTLS Active) ---"
  require_cmd kubectl

  if kubectl get namespace ingress-nginx >/dev/null 2>&1; then
    record_fail "Namespace 'ingress-nginx' still exists"
  else
    record_pass "Namespace 'ingress-nginx' is removed"
  fi

  local mtls_mode
  mtls_mode="$(kubectl -n apps get peerauthentication apps-mtls-policy -o jsonpath='{.spec.mtls.mode}' 2>/dev/null || echo 'missing')"
  if [[ "${mtls_mode}" == "STRICT" ]]; then
    record_pass "PeerAuthentication mode in 'apps' is STRICT"
  else
    record_fail "Expected PeerAuthentication mode STRICT, got '${mtls_mode}'"
  fi

  if kubectl -n apps get authorizationpolicy allow-only-istio-gateway >/dev/null 2>&1; then
    record_pass "AuthorizationPolicy 'allow-only-istio-gateway' is present"
  else
    record_fail "AuthorizationPolicy 'allow-only-istio-gateway' is missing"
  fi

  validate_istio
}

case "${MODE}" in
  all)
    validate_baseline
    validate_istio
    ;;
  baseline) validate_baseline ;;
  istio) validate_istio ;;
  canary) validate_canary ;;
  gateway-api) validate_gateway_api ;;
  post-migration) validate_post_migration ;;
  *) die "Unknown validation mode '${MODE}'. Use: all | baseline | istio | canary | gateway-api | post-migration" ;;
esac

echo "=================================================="
printf ' Summary: %d passed, %d failed\n' "${PASSED}" "${FAILED}"
echo "=================================================="

if (( FAILED > 0 )); then
  exit 1
fi
