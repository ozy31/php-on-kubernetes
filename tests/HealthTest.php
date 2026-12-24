<?php

declare(strict_types=1);

namespace App\Tests;

use App\Health;
use PHPUnit\Framework\TestCase;

final class HealthTest extends TestCase
{
    protected function tearDown(): void
    {
        putenv('APP_ENV');
        @unlink('/tmp/draining');
    }

    public function testReadyWhenConfigured(): void
    {
        putenv('APP_ENV=prod');
        self::assertSame(['status' => 'ok', 'failed' => []], Health::ready());
    }

    public function testNotReadyWithoutConfig(): void
    {
        putenv('APP_ENV');
        self::assertSame(['config'], Health::ready()['failed']);
    }

    public function testDrainingFileTakesThePodOutOfRotation(): void
    {
        putenv('APP_ENV=prod');
        touch('/tmp/draining');
        self::assertSame(['status' => 'fail', 'failed' => ['draining']], Health::ready());
    }
}
