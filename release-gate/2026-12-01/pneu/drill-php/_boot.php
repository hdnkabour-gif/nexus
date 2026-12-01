<?php
// Shared bootstrap for the PNEU R2 + Brevo drill helpers (NEXUS #25, 2026-12-01). Refuses any database
// but the drill's own disposable ones, so these helpers can never run against a company database.
use Illuminate\Contracts\Console\Kernel;
require '/app/vendor/autoload.php';
$app = require '/app/bootstrap/app.php';
$app->make(Kernel::class)->bootstrap();
if (config('database.connections.pgsql.host') !== 'pneu-rc-db' || ! in_array(config('database.connections.pgsql.database'), ['drill', 'drill_restored'], true)) {
    fwrite(STDERR, "REFUSED: not the drill database\n");
    exit(2);
}
