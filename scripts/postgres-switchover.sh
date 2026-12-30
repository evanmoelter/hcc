#!/usr/bin/env bash
set -o errexit
set -o nounset
set -o pipefail

CONTEXT=${1:?usage: postgres-switchover.sh <context> <app> [timeout-seconds]}
APP=${2:?usage: postgres-switchover.sh <context> <app> [timeout-seconds]}
TIMEOUT=${3:-1800}
[[ "${TIMEOUT}" =~ ^[1-9][0-9]*$ ]] || { echo "timeout must be a positive number of seconds, got '${TIMEOUT}'"; exit 1; }

KUSTOMIZATION="${APP}-database"
CLUSTER="${APP}-pg"

flux_cmd() { flux --context "${CONTEXT}" -n flux-system "$@"; }
kube() { kubectl --context "${CONTEXT}" "$@"; }

NAMESPACE=$(kube -n flux-system get kustomization "${KUSTOMIZATION}" -o jsonpath='{.spec.targetNamespace}')
[[ -n "${NAMESPACE}" ]] || { echo "Kustomization ${KUSTOMIZATION} has no targetNamespace"; exit 1; }

cluster_field() { kube -n "${NAMESPACE}" get cluster.postgresql.cnpg.io "${CLUSTER}" -o jsonpath="$1"; }
healthy_state() { cluster_field '{.spec.instances} {.status.readyInstances} {.status.currentPrimary} {.status.phase}'; }

wait_for_state() {
    local expected=$1 deadline=$((SECONDS + TIMEOUT)) state
    while state=$(healthy_state); [[ "${state}" != "${expected}" ]]; do
        if ((SECONDS >= deadline)); then
            echo "Timed out waiting for '${expected}', last state '${state}'"
            return 1
        fi
        echo "$(date +%T) ${state}"
        sleep 10
    done
    echo "$(date +%T) ${state}"
}

suspend_state() { kube -n flux-system get kustomization "${KUSTOMIZATION}" -o jsonpath='{.spec.suspend}'; }

on_exit() {
    local status=$? suspended
    ((status == 0)) && return
    echo
    echo "Switchover of ${CLUSTER} did not finish."
    echo "Inspect: kubectl --context ${CONTEXT} -n ${NAMESPACE} get cluster.postgresql.cnpg.io ${CLUSTER}"
    if ! suspended=$(suspend_state 2>/dev/null); then
        echo "Could not read whether ${KUSTOMIZATION} is suspended; check: flux --context ${CONTEXT} get kustomization ${KUSTOMIZATION}"
    elif [[ "${suspended}" == "true" ]]; then
        echo "${KUSTOMIZATION} is still suspended. Resume it once the cluster is healthy:"
        echo "  flux --context ${CONTEXT} -n flux-system resume kustomization ${KUSTOMIZATION}"
    else
        echo "${KUSTOMIZATION} is not suspended, so Flux holds ${CLUSTER} at the instance count in git."
    fi
    exit "${status}"
}

suspended=$(suspend_state)
[[ "${suspended}" != "true" ]] || { echo "${KUSTOMIZATION} is already suspended"; exit 1; }

OLD_PRIMARY=$(cluster_field '{.status.currentPrimary}')
[[ "$(healthy_state)" == "1 1 ${OLD_PRIMARY} Cluster in healthy state" ]] \
    || { echo "${CLUSTER} must be a healthy single instance, found '$(healthy_state)'"; exit 1; }
OLD_NODE=$(kube -n "${NAMESPACE}" get pod "${OLD_PRIMARY}" -o jsonpath='{.spec.nodeName}')
echo "${CLUSTER} primary is ${OLD_PRIMARY} on ${OLD_NODE}"

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

flux_cmd suspend kustomization "${KUSTOMIZATION}"
suspended=$(suspend_state)
[[ "${suspended}" == "true" ]] || { echo "Flux did not suspend ${KUSTOMIZATION}"; exit 1; }
kube -n "${NAMESPACE}" scale cluster.postgresql.cnpg.io "${CLUSTER}" --replicas=2

deadline=$((SECONDS + TIMEOUT))
until [[ "$(cluster_field '{.status.readyInstances}')" == "2" ]]; do
    ((SECONDS < deadline)) || { echo "Timed out waiting for the replica"; exit 1; }
    echo "$(date +%T) $(healthy_state)"
    sleep 10
done

NEW_PRIMARY=$(kube -n "${NAMESPACE}" get pods -l "cnpg.io/cluster=${CLUSTER},cnpg.io/podRole=instance" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -vx "${OLD_PRIMARY}")
NEW_NODE=$(kube -n "${NAMESPACE}" get pod "${NEW_PRIMARY}" -o jsonpath='{.spec.nodeName}')
[[ "${NEW_NODE}" != "${OLD_NODE}" ]] || { echo "${NEW_PRIMARY} landed on ${OLD_NODE} too"; exit 1; }
echo "Replica ${NEW_PRIMARY} is ready on ${NEW_NODE}"

if [[ "$(cluster_field '{.status.targetPrimary}')" == "${OLD_PRIMARY}" ]]; then
    kube -n "${NAMESPACE}" patch cluster.postgresql.cnpg.io "${CLUSTER}" --subresource=status --type=json -p "[
        {\"op\": \"test\", \"path\": \"/status/targetPrimary\", \"value\": \"${OLD_PRIMARY}\"},
        {\"op\": \"replace\", \"path\": \"/status/targetPrimary\", \"value\": \"${NEW_PRIMARY}\"},
        {\"op\": \"add\", \"path\": \"/status/targetPrimaryTimestamp\", \"value\": \"$(date -u +%Y-%m-%dT%H:%M:%S.000000Z)\"},
        {\"op\": \"add\", \"path\": \"/status/phase\", \"value\": \"Switchover in progress\"},
        {\"op\": \"add\", \"path\": \"/status/phaseReason\", \"value\": \"Switching over to ${NEW_PRIMARY}\"}
    ]" || [[ "$(cluster_field '{.status.targetPrimary}')" == "${NEW_PRIMARY}" ]]
fi

wait_for_state "2 2 ${NEW_PRIMARY} Cluster in healthy state"

flux_cmd resume kustomization "${KUSTOMIZATION}" --timeout "${TIMEOUT}s"
wait_for_state "1 1 ${NEW_PRIMARY} Cluster in healthy state"

echo "${CLUSTER} primary moved from ${OLD_PRIMARY} on ${OLD_NODE} to ${NEW_PRIMARY} on ${NEW_NODE}"
