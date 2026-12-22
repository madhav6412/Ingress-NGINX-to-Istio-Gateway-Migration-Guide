#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kubectl

V1_WEIGHT="${1:-50}"
V2_WEIGHT="${2:-50}"

if ! [[ "${V1_WEIGHT}" =~ ^[0-9]+$ && "${V2_WEIGHT}" =~ ^[0-9]+$ ]]; then
  die "Weights must be non-negative integers. Usage: $0 <v1_weight> <v2_weight>"
fi

if (( V1_WEIGHT + V2_WEIGHT != 100 )); then
  die "Weights must sum to 100 (got ${V1_WEIGHT} + ${V2_WEIGHT})."
fi

log "Shifting echo.istio.local traffic weights to v1=${V1_WEIGHT}% / v2=${V2_WEIGHT}%..."
kubectl -n apps patch virtualservice echo-virtualservice \
  --type='merge' \
  -p "{
    \"spec\": {
      \"http\": [
        {
          \"name\": \"echo-canary\",
          \"match\": [{\"uri\": {\"prefix\": \"/\"}}],
          \"route\": [
            {
              \"destination\": {\"host\": \"echo.apps.svc.cluster.local\", \"subset\": \"v1\", \"port\": {\"number\": 8080}},
              \"weight\": ${V1_WEIGHT}
            },
            {
              \"destination\": {\"host\": \"echo.apps.svc.cluster.local\", \"subset\": \"v2\", \"port\": {\"number\": 8080}},
              \"weight\": ${V2_WEIGHT}
            }
          ],
          \"headers\": {\"response\": {\"set\": {\"x-edge-controller\": \"istio-gateway\"}}},
          \"timeout\": \"5s\",
          \"retries\": {\"attempts\": 2, \"perTryTimeout\": \"2s\", \"retryOn\": \"5xx,reset,connect-failure\"}
        }
      ]
    }
  }"

sleep 2
ok "Updated echo-virtualservice weights: v1=${V1_WEIGHT}%, v2=${V2_WEIGHT}%."
