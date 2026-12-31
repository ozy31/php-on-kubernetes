# php-on-kubernetes

[![ci](https://github.com/ozy31/php-on-kubernetes/actions/workflows/ci.yml/badge.svg)](https://github.com/ozy31/php-on-kubernetes/actions/workflows/ci.yml)

PHP-FPM and nginx on Kubernetes, with the details that decide whether a PHP
platform behaves under load and during deploys:

- **Graceful shutdown that really waits.** The kubelet sends SIGTERM, which
  makes php-fpm signal its workers mid-request. The chart drains first, then
  sends SIGQUIT and waits.
- **Autoscaling on saturation, not CPU.** PHP workers mostly wait on I/O, so
  CPU stays low while every worker is busy. KEDA scales on requests in flight
  per pod, counted by nginx.
- **A worker pool sized from memory.** `pm = static`, and the chart refuses to
  render a pool that cannot fit the container's memory limit.
- **Probes that restart the right thing.** Liveness only restarts a hung
  php-fpm. A slow database takes the pod out of the Service instead.

Every claim below is checked by CI on a kind cluster on every push.

## Results from CI

From the `e2e on kind` job: KEDA 2.21.2, `fpm.maxChildren=8`,
`targetSaturation=0.7` (6 requests in flight per pod), fortio with 48
connections, each request doing 500 ms of I/O-like waiting:

```
time     replicas  in-flight/pod  cpu (php containers)
10:28:03 2         1              4m
10:28:13 6         7              4m
10:28:34 8         6              18m 8m 9m 7m 8m 7m
10:28:44 10        4              18m 8m 9m 7m 8m 7m
10:29:25 10        5              8m 7m 9m 6m 8m 9m 8m 8m 6m 6m

Code 200 : 7970 (100.0 %)
All done 7970 calls, 544.006 ms avg, 88.2 qps
max ready replicas: 10 (min 2)
```

No php container went above 18 millicores of its 250m request. A CPU-based
HPA would have stayed at 2 pods, which is 16 workers for 48 concurrent
requests, or roughly 1.5 s per request instead of 0.54 s.

Graceful shutdown, same job: a 4 s request is sent to a pod, and the pod is
deleted 1 s later.

| | Result |
| --- | --- |
| Chart as shipped | HTTP 200 after **4.00 s**, pod gone after 6 s |
| Same pod without the preStop hooks (measured on kind) | HTTP 200 after **1.56 s**: the work was cut short |

The second row is why the test checks the duration and not only the status
code. On SIGTERM php-fpm signals its workers. Here that ended a `usleep()`
early. In a real application it aborts a query or an HTTP call halfway
through, and the client may still get a 200.

## Layout

```
app/                    a small PHP app: /api, /api/work?ms=, /readyz, /metrics
docker/php/             php.ini, pool and global php-fpm config, FastCGI liveness script
docker/nginx/           nginx config, including the in-flight endpoint
Dockerfile              two targets: php and nginx
chart/                  Helm chart: Deployment, Service, PDB, Ingress, ScaledObject
test/                   graceful-shutdown.sh, autoscale.sh
docs/                   recorded runs
.github/workflows/ci.yml
```

## Run it

```bash
kind create cluster --name pok
docker build --target php   -t php-on-kubernetes-php:dev .
docker build --target nginx -t php-on-kubernetes-nginx:dev .
kind load docker-image php-on-kubernetes-php:dev php-on-kubernetes-nginx:dev --name pok

helm repo add kedacore https://kedacore.github.io/charts
helm install keda kedacore/keda -n keda --create-namespace --wait
helm install app chart --set autoscaling.enabled=true --set image.pullPolicy=Never --wait

helm test app --logs     # smoke pod: /readyz through nginx to php-fpm, /api, 404 on unknown paths

test/graceful-shutdown.sh
test/autoscale.sh app 120 48 500
```

Values most services set beyond the defaults:

```yaml
envFrom:                         # credentials from Secrets, never in `env`
  - secretRef: { name: booking-db }
serviceAccount:                  # only when the app calls AWS (Pod Identity or IRSA)
  create: true
priorityClassName: user-facing   # preempt batch work when capacity is short
podLabels: { team: booking, cost-center: "42" }
autoscaling:
  enabled: true
  scaleDown: { stabilizationWindowSeconds: 300, percentPerMinute: 20 }
```

All of them are checked by `chart/values.schema.json`: a typo such as
`envFrom[0].secret` fails at `helm install`, not at runtime.

`kubectl top` in `autoscale.sh` needs metrics-server (on kind:
`--kubelet-insecure-tls`). Without it the CPU column shows `n/a` and the
test still runs.

## Releases

A `v*.*.*` tag publishes to GHCR:

- `ghcr.io/ozy31/php-on-kubernetes-php` and `-nginx`, multi-arch (amd64 and arm64),
  with SBOM and provenance attestations and a keyless cosign signature;
- the chart as `oci://ghcr.io/ozy31/charts/php-fpm-app`, with its image
  defaults pointing at the same release.

```bash
helm install app oci://ghcr.io/ozy31/charts/php-fpm-app --version 0.1.0
cosign verify ghcr.io/ozy31/php-on-kubernetes-php:0.1.0 \
  --certificate-identity-regexp 'https://github.com/ozy31/php-on-kubernetes/.github/workflows/release.yml@refs/tags/.*' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Design

### Two containers, one pod, a unix socket

nginx and php-fpm run as separate containers so each has its own image,
resources, probes and shutdown. They share a memory-backed `emptyDir` with
the FastCGI socket. There is no TCP port for php-fpm and no network hop. The
socket is mode 0666 because nginx and php-fpm run as different uids, and only
this pod can see the volume.

### Sizing the pool

`pm = static` gives a fixed number of workers, so memory use is predictable
and the scheduler's memory request is honest. Scale out with pods, not with
`pm = dynamic` inside a pod. The chart computes:

```
php memory limit >= maxChildren x workerMemoryMiB + overheadMiB
```

and fails `helm template` otherwise:

```
php memory limit 576Mi cannot hold fpm.maxChildren=12 x 48Mi + 160Mi overhead = 736Mi;
raise the limit or lower maxChildren
```

To get `workerMemoryMiB` for a real application, measure the resident size of
workers after a load test (`ps -o rss` in the php container) and add
headroom. The default of 48 Mi is for this demo app. `pm.max_requests`
recycles workers to cap slow memory growth.

### Probes

| Probe | Container | Checks | Restarts on failure |
| --- | --- | --- | --- |
| liveness | php | FastCGI ping straight to php-fpm (`fpm-ping`) | php-fpm only, when it is hung |
| liveness | nginx | `/livez`, answered by nginx itself | nginx only |
| readiness | nginx | `/readyz`, through nginx to PHP | nothing: the pod leaves the Service |

Readiness never feeds liveness. If the database is slow, pods stop receiving
traffic until it recovers. They are not restarted in a loop, which would make
the outage worse.

### Graceful shutdown

When a pod is deleted, several things happen in parallel: the endpoint
controller removes the pod from the Service, load balancers deregister it,
and the kubelet runs preStop and then sends SIGTERM. The chart's preStop for
each container:

1. keeps serving for `drainSeconds` (5 s), long enough for traffic to stop
   arriving;
2. sends the graceful signal (`kill -QUIT 1` for php-fpm, `nginx -s quit`);
3. waits for the process to exit. php-fpm finishes running requests for up to
   `process_control_timeout`.

`terminationGracePeriodSeconds` is derived as drain + shutdown timeout + 10 s.
Kubernetes 1.33 added `lifecycle.stopSignal` (behind a feature gate), which
will make step 2 simpler once it is generally available.

### Autoscaling signal

The obvious signal is php-fpm's own status (`fpm_get_status()` or the
`pm.status_path` page). It does not work for scaling. That request is
served by a php-fpm worker, so when every worker is busy it waits in the
backlog like any other request. Measured with 4 workers and 8 requests of
3 s each:

| Source | Answered after | Reported |
| --- | --- | --- |
| php-fpm status, from PHP | 5.5 s | 75% busy, empty queue (the peak had passed) |
| nginx `$connections_writing` | 12 ms | 9 in flight (8 + itself) |

So nginx answers `/internal/inflight` itself, and the ScaledObject targets
`maxChildren x targetSaturation` in-flight requests per pod. php-fpm's status
is still exported on `/metrics` for dashboards: max-children-reached and the
listen queue are useful alerts.

Trigger sources, set with `autoscaling.trigger`:

| Trigger | How | Needs |
| --- | --- | --- |
| `metrics-api` (default) | KEDA polls `/internal/inflight` through the Service, i.e. one pod per poll, used as the per-pod average | nothing |
| `prometheus` | `sum(nginx_inflight_requests)` over the pods, scraped from `/internal/inflight.prom` | Prometheus; the chart adds scrape annotations |
| `datadog` | the same sum from Datadog | Datadog agent (the chart adds OpenMetrics check annotations) and a `ClusterTriggerAuthentication` |

An optional cron trigger (`autoscaling.businessHours`) keeps a floor during
the market's working hours, in its own time zone, so the first morning spike
does not wait for new nodes.

### Load balancing and keepalive

kube-proxy balances per connection. In the first autoscaling run the load
generator used keepalive: KEDA scaled 2 to 11 pods, but the 48 connections
stayed on the two original pods, the new pods sat idle, and latency stayed
around 1.5 s. Scale-out only helps if requests are spread per request. An ALB
in IP mode or an ingress controller does this. Internal clients that hold
long-lived connections need client-side balancing or a connection lifetime.

### Datadog

- `--build-arg DD_TRACE_VERSION=2.1.3` installs the PHP tracer. CI checks
  that it loads and that php-fpm still works with no agent and a read-only
  root filesystem.
- `datadog.enabled=true` adds the `tags.datadoghq.com/*` labels, derives
  `DD_SERVICE`, `DD_ENV` and `DD_VERSION` from them, and sends traces to the
  node's agent through `status.hostIP`. It also turns on log injection.
  Traces, logs, metrics and deployment events then share one
  service/env/version.

### Network policy

`networkPolicy.enabled=true` lets only the pod's own namespace, listed
ingress namespaces or CIDRs (for an ALB in IP mode, the VPC CIDR), and
KEDA (plus Prometheus with that trigger) reach port 8080. CI enables it on
kind and checks that a caller in the same namespace gets HTTP 200, a caller
in another namespace cannot connect, the ScaledObject still reads its
metric, and the probes keep the pods Ready. Egress is left open on purpose:
database and API addresses differ per environment.

### Security

Both containers run as numeric non-root uids with read-only root
filesystems, all capabilities dropped and `RuntimeDefault` seccomp. The pod
does not mount a service account token, also when `serviceAccount.create` is
on (the EKS Pod Identity and IRSA credentials come through their own projected
volumes). The kind e2e checks all of this in the running pod. opcache uses
`validate_timestamps=0` because the image is immutable. `expose_php` and
`server_tokens` are off. The Ingress only routes `/api`, so `/internal` and
`/metrics` stay inside the cluster.

## Related

- [terraform-aws-eks-platform](https://github.com/ozy31/terraform-aws-eks-platform): EKS, Karpenter and the KEDA addon this chart expects
- [platform-ci-templates](https://github.com/ozy31/platform-ci-templates): `php-service-ci` and the GitOps promotion flow
- [slo-as-code](https://github.com/ozy31/slo-as-code): SLOs and burn-rate alerts for the same service, for Prometheus or Datadog

## License

MIT
