<?php
// Usage: php db-identity.php <expected system_identifier>
// Proves the resolved connection reaches the drill's own disposable PostgreSQL server (its cluster
// system_identifier, read by the script straight from that container) before anything else runs.
require __DIR__.'/_boot.php';
use Illuminate\Support\Facades\DB;
$expected = (string) ($argv[1] ?? '');
if (! preg_match('/^\d{10,}$/', $expected)) { fwrite(STDERR, "REFUSED: expected system_identifier missing\n"); exit(2); }
$row = DB::selectOne('select system_identifier::text as id, current_database() as db from pg_control_system()');
$ok = $row && $row->id === $expected && $row->db === config('database.connections.pgsql.database');
echo json_encode(['identity_ok' => $ok, 'database' => $row->db ?? null]), "\n";
if (! $ok) { fwrite(STDERR, "REFUSED: connected to a different PostgreSQL server than the drill database\n"); exit(3); }
