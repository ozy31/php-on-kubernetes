<?php

declare(strict_types=1);

namespace App\Tests;

use App\Fpm;
use PHPUnit\Framework\TestCase;

final class FpmTest extends TestCase
{
    public function testDoesNotCountTheStatusRequestItself(): void
    {
        $s = Fpm::fromStatus(['active-processes' => 1, 'total-processes' => 8, 'listen-queue' => 0]);
        self::assertSame(0, $s['active']);
        self::assertSame(0.0, $s['busy_percent']);
    }

    public function testSaturationAddsTheQueueAndCanExceedOneHundred(): void
    {
        $s = Fpm::fromStatus(['active-processes' => 9, 'total-processes' => 8, 'listen-queue' => 4, 'max-children-reached' => 3]);
        self::assertSame(8, $s['active']);
        self::assertSame(100.0, $s['busy_percent']);
        self::assertSame(150.0, $s['saturation_percent']);
        self::assertSame(3, $s['max_children_reached']);
    }

    public function testOutsidePhpFpmEverythingIsZero(): void
    {
        self::assertSame(0, Fpm::fromStatus([])['total']);
        self::assertSame(0, Fpm::status()['total'], 'the CLI has no fpm_get_status() pool');
    }

    public function testPrometheusOutputHasEveryGauge(): void
    {
        $out = Fpm::prometheus();
        foreach (['phpfpm_active_processes', 'phpfpm_total_processes', 'phpfpm_listen_queue', 'phpfpm_saturation_percent', 'phpfpm_max_children_reached_total'] as $m) {
            self::assertMatchesRegularExpression('/^' . $m . ' [0-9.]+$/m', $out);
        }
    }
}
