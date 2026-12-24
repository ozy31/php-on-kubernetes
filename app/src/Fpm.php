<?php

declare(strict_types=1);

namespace App;

/**
 * Worker saturation of this pod's php-fpm pool, read in-process with
 * fpm_get_status(), for dashboards and alerts.
 *
 * Not the autoscaling signal: this code runs in a php-fpm worker, so when
 * every worker is busy the request for it waits in the backlog like any
 * other and reports after the peak has passed. Scaling reads nginx's
 * in-flight count instead (/internal/inflight in the nginx config).
 */
final class Fpm
{
    /** @return array{active: int, total: int, busy_percent: float, listen_queue: int, saturation_percent: float, max_children_reached: int} */
    public static function status(): array
    {
        $s = function_exists('fpm_get_status') ? fpm_get_status() : false;

        return self::fromStatus($s === false ? [] : $s);
    }

    /**
     * The arithmetic, separate from fpm_get_status() so it can be tested without php-fpm.
     *
     * @param array<string, mixed> $s fpm_get_status() output
     * @return array{active: int, total: int, busy_percent: float, listen_queue: int, saturation_percent: float, max_children_reached: int}
     */
    public static function fromStatus(array $s): array
    {
        if (!isset($s['active-processes'], $s['total-processes'])) {
            return ['active' => 0, 'total' => 0, 'busy_percent' => 0.0, 'listen_queue' => 0, 'saturation_percent' => 0.0, 'max_children_reached' => 0];
        }
        // The request reading the status occupies a worker itself; do not count it.
        $active = max(0, self::int($s['active-processes']) - 1);
        $total = max(1, self::int($s['total-processes']));
        $queue = self::int($s['listen-queue'] ?? 0);

        return [
            'active' => $active,
            'total' => $total,
            'busy_percent' => round($active * 100 / $total, 1),
            'listen_queue' => $queue,
            // Busy workers plus queued requests, per worker. Above 100 the pod is overloaded,
            // and the number says by how much.
            'saturation_percent' => round(($active + $queue) * 100 / $total, 1),
            'max_children_reached' => self::int($s['max-children-reached'] ?? 0),
        ];
    }

    private static function int(mixed $v): int
    {
        return is_numeric($v) ? (int) $v : 0;
    }

    /** Prometheus text format for the same numbers. */
    public static function prometheus(): string
    {
        $s = self::status();

        return implode("\n", [
            '# HELP phpfpm_active_processes Workers handling a request (excluding this scrape).',
            '# TYPE phpfpm_active_processes gauge',
            'phpfpm_active_processes ' . $s['active'],
            '# HELP phpfpm_total_processes Workers in the pool.',
            '# TYPE phpfpm_total_processes gauge',
            'phpfpm_total_processes ' . $s['total'],
            '# HELP phpfpm_listen_queue Requests waiting for a free worker.',
            '# TYPE phpfpm_listen_queue gauge',
            'phpfpm_listen_queue ' . $s['listen_queue'],
            '# HELP phpfpm_saturation_percent (busy workers + queued requests) / workers x 100.',
            '# TYPE phpfpm_saturation_percent gauge',
            'phpfpm_saturation_percent ' . $s['saturation_percent'],
            '# HELP phpfpm_max_children_reached_total Times the pool hit pm.max_children.',
            '# TYPE phpfpm_max_children_reached_total counter',
            'phpfpm_max_children_reached_total ' . $s['max_children_reached'],
            '',
        ]);
    }
}
