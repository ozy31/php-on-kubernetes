#!/usr/bin/env bash
# I/O-bound load against the Service and a record of what scales: replicas,
# in-flight per pod and CPU. Passes when KEDA scales above minReplicas.
#   test/autoscale.sh [release] [seconds] [concurrency] [request-ms]
set -euo pipefail
REL="${1:-app}"; SECS="${2:-120}"; CONC="${3:-48}"; MS="${4:-500}"
k() { kubectl ${KUBE_CONTEXT:+--context "$KUBE_CONTEXT"} "$@"; }

min="$(k get scaledobject "$REL" -o jsonpath='{.spec.minReplicaCount}')"
k delete pod loadgen --ignore-not-found --wait=true >/dev/null
# -keepalive=false: kube-proxy balances per connection, so long-lived keepalive
# connections stay pinned to the pods that existed when the test started and new
# pods would sit idle. An ALB or ingress controller balances per request.
k run loadgen --image=fortio/fortio:1.69.5 --restart=Never -- \
  load -c "$CONC" -qps 0 -t "${SECS}s" -timeout 10s -keepalive=false "http://$REL/api/work?ms=$MS" >/dev/null
echo "load: $CONC connections, ${MS}ms per request, ${SECS}s; minReplicas=$min"
printf '%-8s %-9s %-14s %s\n' time replicas in-flight/pod "cpu (php containers)"
max=0
end=$(( $(date +%s) + SECS + 20 ))
while (( $(date +%s) < end )); do
  r="$(k get deploy "$REL" -o jsonpath='{.status.readyReplicas}')"; r="${r:-0}"
  inflight="$(k get --raw "/api/v1/namespaces/default/services/$REL:http/proxy/internal/inflight" 2>/dev/null | jq -r .in_flight 2>/dev/null || echo ?)"
  cpu="$(k top pod -l app.kubernetes.io/instance="$REL" --containers --no-headers 2>/dev/null | awk '$2=="php"{print $3}' | tr '\n' ' ' || true)" 
  printf '%-8s %-9s %-14s %s\n' "$(date +%H:%M:%S)" "$r" "$inflight" "${cpu:-n/a}"
  (( r > max )) && max=$r
  sleep 10
done
k logs loadgen 2>/dev/null | grep -E "^(All done|Code 200|Sockets used)" || true
k delete pod loadgen --ignore-not-found --wait=false >/dev/null
echo "max ready replicas: $max (min $min)"
(( max > min )) || { echo "FAIL: did not scale"; exit 1; }
echo ok
