<?php

declare(strict_types=1);

require __DIR__ . '/../src/Health.php';
require __DIR__ . '/../src/Fpm.php';

use App\Fpm;
use App\Health;

$uri = $_SERVER['REQUEST_URI'] ?? '/';
$path = is_string($uri) ? (parse_url($uri, PHP_URL_PATH) ?: '/') : '/';

/** @param array<string, mixed> $body */
function json(int $code, array $body): void
{
    http_response_code($code);
    header('Content-Type: application/json');
    echo json_encode($body, JSON_THROW_ON_ERROR | JSON_UNESCAPED_SLASHES), "\n";
}

switch ($path) {
    case '/readyz':
        $r = Health::ready();
        json($r['status'] === 'ok' ? 200 : 503, $r);
        break;

    // Internal endpoints. nginx only serves them on the pod port, never through the Ingress host.
    case '/internal/fpm':
        json(200, Fpm::status());
        break;
    case '/metrics':
        header('Content-Type: text/plain; version=0.0.4');
        echo Fpm::prometheus();
        break;

    // A typical request: a little CPU and a lot of waiting (database, cache, other services).
    // ?ms= sets the wait, so a load test can show the difference between CPU and saturation.
    case '/api/work':
        $raw = $_GET['ms'] ?? '100';
        $ms = min(5000, max(0, is_numeric($raw) ? (int) $raw : 100));
        $hash = hash('sha256', random_bytes(64));
        usleep($ms * 1000);
        json(200, ['waited_ms' => $ms, 'pod' => gethostname(), 'hash' => substr($hash, 0, 12)]);
        break;

    case '/':
    case '/api':
        json(200, ['service' => 'php-on-kubernetes', 'env' => getenv('APP_ENV') ?: 'unset', 'pod' => gethostname()]);
        break;

    default:
        json(404, ['error' => 'not found']);
}
