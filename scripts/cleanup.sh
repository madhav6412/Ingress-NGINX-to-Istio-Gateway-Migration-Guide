#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_cmd kind

log "Tearing down Kind cluster '${CLUSTER_NAME}'..."
if kind get clusters | grep -qx "${CLUSTER_NAME}"; then
  kind delete cluster --name "${CLUSTER_NAME}"
  ok "Kind cluster deleted."
else
  log "Cluster '${CLUSTER_NAME}' does not exist."
fi

rm -rf "${BIN_DIR}" "${CERTS_DIR}"
ok "Local cleanup complete."
