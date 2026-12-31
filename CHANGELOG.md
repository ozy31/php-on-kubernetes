# Changelog

All notable changes to the chart and images. Versions match the `v*.*.*` tags
that publish to GHCR (see [Releases](README.md#releases)).

## [Unreleased]

### Added
- `envFrom` for Secrets and ConfigMaps, schema-checked.
- Optional `serviceAccount` (Pod Identity / IRSA); the API token stays unmounted.
- `podLabels`, `podAnnotations`, `priorityClassName`.
- `autoscaling.scaleDown.stabilizationWindowSeconds` and `percentPerMinute`.
- `helm test` smoke pod, run in the kind e2e.
- e2e assertions on the running pod: no API token, read-only root, non-root uids.

### Changed
- The PHPUnit result cache is no longer tracked.

## [0.1.0]

First release: PHP-FPM + nginx in one pod over a unix socket, graceful shutdown
that waits for in-flight requests, pool sized from the memory limit, KEDA
autoscaling on saturation (metrics-api, Prometheus or Datadog), optional
Datadog APM, NetworkPolicy and PodMonitor, values schema, signed multi-arch
images and the chart on GHCR.

[Unreleased]: https://github.com/ozy31/php-on-kubernetes/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/ozy31/php-on-kubernetes/releases/tag/v0.1.0
