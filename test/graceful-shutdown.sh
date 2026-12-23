#!/usr/bin/env bash
# Deletes a pod while it is serving a long request and checks the request still
# succeeds: preStop drains, then php-fpm and nginx stop gracefully on SIGQUIT.
#   test/graceful-shutdown.sh [release] [request-ms]
set -euo pipefail
REL="${1:-app}"; MS="${2:-4000}"  # the app caps ?ms at 5000
k() { kubectl ${KUBE_CONTEXT:+--context "$KUBE_CONTEXT"} "$@"; }

k get pod curl >/dev/null 2>&1 || k run curl --image=curlimages/curl:8.11.1 --restart=Never --command -- sleep 3600 >/dev/null
k wait --for=condition=Ready pod/curl --timeout=120s >/dev/null

k rollout status deploy/"$REL" --timeout=180s >/dev/null
# A Ready pod that is not already terminating.
pod="$(k get pod -l app.kubernetes.io/instance="$REL" -o json | jq -r '[.items[]
  | select(.metadata.deletionTimestamp == null)
  | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))][0].metadata.name')"
[[ -n "$pod" && "$pod" != "null" ]] || { echo "no ready pod"; exit 1; }
ip="$(k get pod "$pod" -o jsonpath='{.status.podIP}')"
out="$(mktemp)"

echo "request ${MS}ms to $pod, deleting the pod 1s later"
k exec curl -- curl -s -o /dev/null -w '%{http_code} %{time_total}' "http://$ip:8080/api/work?ms=$MS" > "$out" 2>&1 &
req=$!
sleep 1
start=$(date +%s)
k delete pod "$pod" --wait=true >/dev/null
echo "pod gone after $(( $(date +%s) - start ))s"
wait "$req" || true
read -r code secs < "$out" || true
echo "in-flight request: HTTP ${code:-none} after ${secs:-?}s"
[[ "${code:-}" == "200" ]] || { echo "FAIL: request failed"; exit 1; }
# A 200 alone is not enough: on SIGTERM php-fpm signals its workers, which can end the
# request early (here usleep returns, in real code a query is aborted) and still reply.
awk -v s="${secs:-0}" -v ms="$MS" 'BEGIN { exit (s * 1000 >= ms - 100) ? 0 : 1 }' \
  || { echo "FAIL: request ended after ${secs}s, before its ${MS}ms of work"; exit 1; }
echo "ok"
