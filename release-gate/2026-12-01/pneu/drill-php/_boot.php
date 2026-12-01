<?php
// Shared bootstrap for the PNEU R2 + Brevo drill helpers (NEXUS #25, 2026-12-01). Refuses, BEFORE any
// database connection, anything but the drill's own disposable database: a DB_URL (which Laravel would
// use instead of the host/database below), another connection, host, port or database name.
use Illuminate\Contracts\Console\Kernel;
require '/app/vendor/autoload.php';
$app = require '/app/bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();
$c = config('database.connections.pgsql');
$problems = array_filter([
    config('database.default') !== 'pgsql' ? 'the default connection is not pgsql' : null,
    filled($c['url'] ?? null) ? 'DB_URL is set (it would replace the drill host and database)' : null,
    ($c['host'] ?? null) !== 'pneu-rc-db' ? 'the host is not the drill database' : null,
    (string) ($c['port'] ?? '') !== (string) getenv('DRILL_DB_PORT') || getenv('DRILL_DB_PORT') === false ? 'the port is not the drill database port' : null,
    ! in_array($c['database'] ?? null, ['drill', 'drill_restored'], true) ? 'the database is not drill / drill_restored' : null,
]);
if ($problems) {
    fwrite(STDERR, 'REFUSED: '.implode('; ', $problems)."\n");
    exit(2);
}
