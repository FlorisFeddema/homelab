#!/usr/bin/env bash

set -euo pipefail

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2
}

readonly credentials_dir="${DEVCONTAINER_CREDENTIALS_DIR:-"${HOME}/.config/homelab-devcontainer"}"
readonly service_account_namespace="homelab-devcontainer"

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <devcontainer-user>" >&2
    exit 1
fi

readonly service_account_name="$1"
readonly token_secret_name="${service_account_name}-token"

if ! command -v kubectl >/dev/null; then
    echo "kubectl is required to create the Kubernetes reader credentials." >&2
    exit 1
fi

if ! command -v talosctl >/dev/null; then
    echo "talosctl is required to create the Talos reader credentials." >&2
    exit 1
fi

if ! command -v jq >/dev/null; then
    echo "jq is required to read the active Talos configuration." >&2
    exit 1
fi

if [[ -z "${TALOSCONFIG:-}" ]]; then
    echo "Set TALOSCONFIG to an administrator Talos configuration before running this script." >&2
    exit 1
fi

log "Bootstrapping read-only credentials for ${service_account_name}."
log "Using credentials directory: ${credentials_dir}"

if [[ ! -f "${TALOSCONFIG}" ]]; then
    echo "TALOSCONFIG does not exist: ${TALOSCONFIG}" >&2
    exit 1
fi

talos_nodes="$(talosctl config info --output json | jq -r '.endpoints | join(",")')"
if [[ -z "${talos_nodes}" ]]; then
    echo "The active Talos configuration must include at least one endpoint to use as a node." >&2
    exit 1
fi

log "Checking for the ${service_account_namespace} namespace."
if ! kubectl get namespace "${service_account_namespace}" >/dev/null; then
    echo "The ${service_account_namespace} namespace is not available. Wait for Argo CD to sync the devcontainer-users app." >&2
    exit 1
fi

token=""
log "Waiting for the ${token_secret_name} service account token secret."
for attempt in $(seq 1 30); do
    if token="$(kubectl --namespace "${service_account_namespace}" get secret "${token_secret_name}" --output jsonpath='{.data.token}' 2>/dev/null)" && [[ -n "${token}" ]]; then
        log "Service account token secret is available."
        break
    fi
    if (( attempt % 5 == 0 )); then
        log "Still waiting for the service account token secret (${attempt}/30)."
    fi
    sleep 1
done

if [[ -z "${token}" ]]; then
    echo "Timed out waiting for the service account token secret." >&2
    exit 1
fi

log "Decoding the Kubernetes credential."
if base64 --decode </dev/null >/dev/null 2>&1; then
    token="$(printf '%s' "${token}" | base64 --decode)"
else
    token="$(printf '%s' "${token}" | base64 -D)"
fi

log "Reading the active Kubernetes server and certificate authority."
cluster_server="$(kubectl config view --minify --raw --output jsonpath='{.clusters[0].cluster.server}')"
cluster_ca_data="$(kubectl config view --minify --raw --output jsonpath='{.clusters[0].cluster.certificate-authority-data}')"

if [[ -z "${cluster_server}" || -z "${cluster_ca_data}" ]]; then
    echo "The active kubeconfig context must include a server and embedded certificate authority data." >&2
    exit 1
fi

umask 077
mkdir -p "${credentials_dir}"

log "Writing the read-only kubeconfig."
cat > "${credentials_dir}/kubeconfig" <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: gerador
    cluster:
      certificate-authority-data: ${cluster_ca_data}
      server: ${cluster_server}
contexts:
  - name: ${service_account_name}
    context:
      cluster: gerador
      namespace: default
      user: ${service_account_name}
current-context: ${service_account_name}
users:
  - name: ${service_account_name}
    user:
      token: ${token}
EOF

log "Generating the read-only Talos configuration."
talosctl config new --roles=os:reader --nodes "${talos_nodes}" "${credentials_dir}/talosconfig"

log "Read-only Kubernetes and Talos credentials written to ${credentials_dir}."
