<?php

declare(strict_types=1);

namespace App;

/**
 * Readiness checks the things a request needs. Liveness is not answered
 * here at all: the php-fpm container is probed over FastCGI ping, so a slow
 * dependency takes the pod out of the Service instead of restarting it.
 */
final class Health
{
    /** @return array{status: string, failed: list<string>} */
    public static function ready(): array
    {
        $failed = [];
        if (getenv('APP_ENV') === false) {
            $failed[] = 'config';
        }
        if (is_file('/tmp/draining')) {
            $failed[] = 'draining';
        }

        return ['status' => $failed === [] ? 'ok' : 'fail', 'failed' => $failed];
    }
}
