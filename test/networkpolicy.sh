#!/usr/bin/env bash
# Enables the chart's NetworkPolicy and checks it does what it says:
# same namespace allowed, another namespace blocked, KEDA can still read the metric,
# and probes keep the pods Ready.
#   test/networkpolicy.sh [release]
set -euo pipefail
REL="${1:-app}"
k() { kubectl ${KUBE_CONTEXT:+--context "$KUBE_CONTEXT"} "$@"; }
h() { helm ${KUBE_CONTEXT:+--kube-context "$KUBE_CONTEXT"} "$@"; }

h upgrade "$REL" chart --reuse-values --set networkPolicy.enabled=true --wait --timeout 3m >/dev/null
k rollout status deploy/"$REL" --timeout=120s >/dev/null
echo "policy applied, pods ready"

code() { # code <namespace> -> HTTP status from a throwaway curl pod (000 = no connection)
  local out
  out="$(k -n "$1" run "np-$RANDOM" --image=curlimages/curl:8.11.1 --restart=Never --rm -i --quiet --command -- \
    curl -s -o /dev/null -m 5 -w '%{http_code}' "http://$REL.default.svc/api" 2>/dev/null || true)"
  echo "${out:0:3}"
}
same="$(code default)"
k create namespace np-outsider --dry-run=client -o yaml | k apply -f - >/dev/null
other="$(code np-outsider)"
echo "same namespace: HTTP $same, other namespace: HTTP $other"
[[ "$same" == "200" ]] || { echo "FAIL: same-namespace caller blocked"; exit 1; }
[[ "$other" == "000" ]] || { echo "FAIL: other namespace was not blocked"; exit 1; }

# KEDA polls from its own namespace; the ScaledObject must keep reading the metric.
sleep 20
ready="$(k get scaledobject "$REL" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
echo "ScaledObject Ready=$ready"
[[ "$ready" == "True" ]] || { k describe scaledobject "$REL" | tail -20; echo "FAIL: KEDA cannot read the metric"; exit 1; }
k delete namespace np-outsider --wait=false >/dev/null
echo ok
