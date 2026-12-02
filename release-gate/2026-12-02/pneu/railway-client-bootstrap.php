<?php
// PNEU CLIENT activation job: create the two database roles and run the migrations without any
// person typing, seeing or copying a database password (same contract as the deployed Fleetora job,
// release-gate/2026-12-01/rent-car/railway-client-start.mjs).
//
// Runs as the Railway service "PNEU-Client-Migrate" (restart NEVER) from the exact release image (/app).
// Railway holds every password: the DB service's bootstrap superuser and two generated role passwords,
// handed to this job through variable references. Nothing secret is printed, even on failure.
//
//  0. Fail-closed configuration: exact PNEU-Client-DB host, owner credentials pinned, generated
//     (non-placeholder, distinct, >= 16 characters) passwords; then database identity checks.
//  1. The bootstrap superuser creates pneu_owner (owns the database and schema; runs migrations) and
//     pneu_app (LOGIN, data access only), without elevated attributes. This happens on an EMPTY
//     database only. A re-run accepts only the exact expected state (idempotent; also the upgrade job).
//  2. PUBLIC loses CREATE on public and CONNECT on the client and `postgres` databases; default
//     privileges are granted BY pneu_owner (proven in release-gate/2026-11-30/pneu/roles-boot-pg18.sh).
//  3. `php artisan migrate --force` runs as pneu_owner, with the bootstrap and runtime secrets removed
//     from its environment and any cached configuration bypassed.
//  4. The migration history becomes read-only for pneu_app; then the runtime role is verified exactly as
//     the web entrypoint will use it (a runtime `migrate --force` must be a no-op).
declare(strict_types=1);

const ROLE_OWNER = 'pneu_owner';
const ROLE_APP = 'pneu_app';
// Exact private host of the PNEU-Client-DB service (Railway names it after the service, as for
// rent-client-db). The legacy database (postgres-ekyj) or any other service is refused.
const EXPECTED_DB_HOST = 'pneu-client-db.railway.internal';
const KNOWN = [
    'incomplete bootstrap configuration', 'invalid private client DB target', 'database host is not PNEU-Client-DB',
    'credentials must be generated values, not placeholders',
    'bootstrap must be a distinct DB owner', 'migration credentials not pinned to the owner role',
    'role passwords must be distinct and at least 16 characters',
    'private client DB not ready within startup budget', 'unexpected database identity',
    'refusing bootstrap on a non-empty or unexpected database', 'unexpected existing role/ownership state',
    'migration job failed; runtime remains blocked', 'runtime grants or schema not ready',
];

function refuse(string $reason): never
{
    throw new RuntimeException($reason);
}

// Placeholders, unrendered Railway references and low-variety values are refused before any connection.
function weakSecret(string $v): bool
{
    if (str_contains($v, '${{') || str_contains($v, '}}') || preg_match('/^<.*>$/s', $v) === 1) {
        return true;
    }
    $l = strtolower($v);
    foreach (['placeholder', 'changeme', 'change-me', 'change_me', 'password', 'secret', 'example', 'temporary', 'dummy', 'sample', 'replace', 'todo', 'xxxx'] as $w) {
        if (str_contains($l, $w)) {
            return true;
        }
    }

    return count(array_unique(str_split($v))) < 8;
}

function connect(string $host, int $port, string $db, string $user, string $password, int $attempts): PDO
{
    for ($i = 0; $i < $attempts; $i++) {
        try {
            $pdo = new PDO("pgsql:host={$host};port={$port};dbname={$db};connect_timeout=4", $user, $password, [
                PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            ]);
            $pdo->exec("SET statement_timeout = '30s'");

            return $pdo;
        } catch (Throwable) {
            // Connection details and server messages are never echoed.
        }
        if ($i + 1 < $attempts) {
            sleep(2);
        }
    }
    refuse('private client DB not ready within startup budget');
}

function ddl(PDO $pdo, string $template, array $args): void
{
    // Identifiers and literals are quoted by PostgreSQL itself (format %I / %L), never by string concatenation.
    $placeholders = implode(',', array_fill(0, count($args), '?::text'));
    $stmt = $pdo->prepare("SELECT format(?, {$placeholders}) AS ddl");
    $stmt->execute([$template, ...$args]);
    $pdo->exec($stmt->fetchColumn());
}

function artisan(array $env, string $user, string $password): int
{
    foreach (['BOOTSTRAP_DB_USER', 'BOOTSTRAP_DB_PASSWORD', 'MIGRATION_ROLE_PASSWORD', 'APP_RUNTIME_ROLE_PASSWORD'] as $k) {
        unset($env[$k]);
    }
    $env['DB_USERNAME'] = $user;
    $env['DB_PASSWORD'] = $password;
    // The image entrypoint may have cached the configuration with other credentials: never use it here.
    $env['APP_CONFIG_CACHE'] = sys_get_temp_dir().'/pneu-bootstrap-nocache-'.bin2hex(random_bytes(6)).'.php';
    $proc = proc_open(['php', '/app/artisan', 'migrate', '--force', '--no-interaction'],
        [0 => ['file', '/dev/null', 'r'], 1 => ['file', '/dev/null', 'w'], 2 => ['file', '/dev/null', 'w']],
        $pipes, '/app', $env);
    if (! is_resource($proc)) {
        return 1;
    }
    $deadline = time() + 240;
    while (($s = proc_get_status($proc))['running']) {
        if (time() > $deadline) {
            proc_terminate($proc, 9);
            proc_close($proc);

            return 1;
        }
        usleep(200000);
    }
    proc_close($proc);

    return (int) $s['exitcode'];
}

try {
    $e = getenv();
    $host = (string) ($e['DB_HOST'] ?? '');
    $db = (string) ($e['DB_DATABASE'] ?? '');
    $port = (int) ($e['DB_PORT'] ?? 5432);
    $drill = ($e['RELEASE_ISOLATED_DRILL'] ?? '') === '1';

    if (($e['APP_ENV'] ?? '') !== 'production') {
        refuse('incomplete bootstrap configuration');
    }
    if (! preg_match('/^[a-z0-9.-]{1,253}$/', $host)
        || ! preg_match('/^[A-Za-z0-9_]{1,63}$/', $db) || $port < 1 || $port > 65535) {
        refuse('invalid private client DB target');
    }
    if (! ($host === EXPECTED_DB_HOST || ($drill && $host === '127.0.0.1'))) {
        refuse('database host is not PNEU-Client-DB');
    }
    foreach (['BOOTSTRAP_DB_USER', 'BOOTSTRAP_DB_PASSWORD', 'MIGRATION_ROLE_PASSWORD', 'APP_RUNTIME_ROLE_PASSWORD', 'DB_USERNAME', 'DB_PASSWORD'] as $k) {
        if (($e[$k] ?? '') === '') {
            refuse('incomplete bootstrap configuration');
        }
    }
    $boot = $e['BOOTSTRAP_DB_USER'];
    $ownerPw = $e['MIGRATION_ROLE_PASSWORD'];
    $appPw = $e['APP_RUNTIME_ROLE_PASSWORD'];
    if (in_array($boot, [ROLE_OWNER, ROLE_APP], true) || ! preg_match('/^[A-Za-z0-9_]{1,63}$/', $boot)) {
        refuse('bootstrap must be a distinct DB owner');
    }
    if ($e['DB_USERNAME'] !== ROLE_OWNER || ! hash_equals($ownerPw, $e['DB_PASSWORD'])) {
        refuse('migration credentials not pinned to the owner role');
    }
    if (strlen($ownerPw) < 16 || strlen($appPw) < 16 || hash_equals($ownerPw, $appPw)
        || hash_equals($ownerPw, $e['BOOTSTRAP_DB_PASSWORD']) || hash_equals($appPw, $e['BOOTSTRAP_DB_PASSWORD'])) {
        refuse('role passwords must be distinct and at least 16 characters');
    }
    if (weakSecret($ownerPw) || weakSecret($appPw) || weakSecret($e['BOOTSTRAP_DB_PASSWORD'])) {
        refuse('credentials must be generated values, not placeholders');
    }

    // ---- 1 + 2. Roles, ownership and privileges (one transaction, serialized) -------------------------
    $c = connect($host, $port, $db, $boot, $e['BOOTSTRAP_DB_PASSWORD'], 90);
    $id = $c->query("SELECT current_database() AS db, current_user AS usr,
        current_setting('server_version_num')::int AS v, pg_is_in_recovery()::int AS replica,
        (SELECT rolsuper::int FROM pg_roles WHERE rolname = current_user) AS su")->fetch();
    if ($id['db'] !== $db || $id['usr'] !== $boot || (int) $id['v'] < 180000 || (int) $id['v'] >= 190000
        || (int) $id['replica'] !== 0 || (int) $id['su'] !== 1) {
        refuse('unexpected database identity');
    }
    $c->beginTransaction();
    $c->exec("SET LOCAL log_statement = 'none'");   // role passwords never reach the server log
    $c->exec('SET LOCAL log_min_duration_statement = -1');
    $c->query('SELECT pg_advisory_xact_lock(72410012)');
    $dbOwner = $c->query('SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = current_database()')->fetchColumn();
    $schemaOwner = $c->query("SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname = 'public'")->fetchColumn();
    $roles = $c->query("SELECT rolname, (rolcanlogin AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)
        AND NOT EXISTS (SELECT 1 FROM pg_auth_members m WHERE m.member = r.oid OR m.roleid = r.oid))::int AS clean
        FROM pg_roles r WHERE rolname IN ('".ROLE_OWNER."', '".ROLE_APP."')")->fetchAll();
    if ($roles === []) {
        $present = (int) $c->query("SELECT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relkind IN ('r','p','v','m','S','f'))::int")->fetchColumn();
        if ($present !== 0 || $dbOwner !== $boot || ! in_array($schemaOwner, ['pg_database_owner', $boot], true)) {
            refuse('refusing bootstrap on a non-empty or unexpected database');
        }
        foreach ([[ROLE_OWNER, $ownerPw], [ROLE_APP, $appPw]] as [$role, $pw]) {
            ddl($c, 'CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD %L', [$role, $pw]);
        }
        ddl($c, 'ALTER DATABASE %I OWNER TO '.ROLE_OWNER, [$db]);
        $c->exec('ALTER SCHEMA public OWNER TO '.ROLE_OWNER);
    } elseif (count($roles) !== 2 || array_sum(array_map(fn ($r) => (int) $r['clean'], $roles)) !== 2
        || $dbOwner !== ROLE_OWNER || $schemaOwner !== ROLE_OWNER) {
        refuse('unexpected existing role/ownership state');
    }
    $c->exec('REVOKE CREATE ON SCHEMA public FROM PUBLIC');
    ddl($c, 'REVOKE CONNECT ON DATABASE %I FROM PUBLIC', [$db]);
    if ($db !== 'postgres' && (int) $c->query("SELECT count(*) FROM pg_database WHERE datname = 'postgres'")->fetchColumn() === 1) {
        $c->exec('REVOKE CONNECT ON DATABASE postgres FROM PUBLIC');
    }
    ddl($c, 'GRANT CONNECT ON DATABASE %I TO '.ROLE_OWNER.', '.ROLE_APP, [$db]);
    $c->exec('GRANT USAGE ON SCHEMA public TO '.ROLE_APP);
    $c->exec('SET LOCAL ROLE '.ROLE_OWNER);
    $c->exec('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO '.ROLE_APP);
    $c->exec('ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO '.ROLE_APP);
    $c->commit();
    echo "PNEU_BOOTSTRAP_ROLES_OK\n";

    // ---- 3. Migrations as the owner role --------------------------------------------------------------
    $childEnv = $e;
    unset($childEnv['RELEASE_ISOLATED_DRILL']);
    if (artisan($childEnv, ROLE_OWNER, $ownerPw) !== 0) {
        refuse('migration job failed; runtime remains blocked');
    }

    // ---- 4. History read-only for the runtime role, then verify the runtime role ----------------------
    $c->beginTransaction();
    $c->query('SELECT pg_advisory_xact_lock(72410012)');
    $c->exec('SET LOCAL ROLE '.ROLE_OWNER);
    $c->exec('REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.migrations FROM '.ROLE_APP);
    $c->exec('GRANT SELECT ON public.migrations TO '.ROLE_APP);
    $c->commit();
    $c = null;

    $r = connect($host, $port, $db, ROLE_APP, $appPw, 3);
    $ok = $r->query("SELECT (current_user = '".ROLE_APP."')::int AS role_ok,
        (current_setting('server_version_num')::int BETWEEN 180000 AND 189999)::int AS pg18,
        (SELECT (NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))::int FROM pg_roles WHERE rolname = current_user) AS unprivileged,
        (NOT EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname = current_user))::int AS no_membership,
        (NOT has_schema_privilege(current_user, 'public', 'CREATE'))::int AS no_create,
        (NOT EXISTS (SELECT 1 FROM pg_database d WHERE d.datname = 'postgres' AND d.datname <> current_database()
            AND has_database_privilege(current_user, d.datname, 'CONNECT')))::int AS no_other_db,
        has_table_privilege(current_user, 'public.migrations', 'SELECT')::int AS history_readable,
        (NOT has_table_privilege(current_user, 'public.migrations', 'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))::int AS history_read_only,
        (NOT EXISTS (SELECT 1 FROM pg_class t JOIN pg_namespace n ON n.oid = t.relnamespace
            WHERE n.nspname = 'public' AND t.relkind IN ('r', 'p') AND t.relname <> 'migrations' AND NOT (
            has_table_privilege(current_user, t.oid, 'SELECT') AND has_table_privilege(current_user, t.oid, 'INSERT')
            AND has_table_privilege(current_user, t.oid, 'UPDATE') AND has_table_privilege(current_user, t.oid, 'DELETE'))))::int AS data_access,
        (NOT EXISTS (SELECT 1 FROM pg_class s JOIN pg_namespace n ON n.oid = s.relnamespace
            WHERE n.nspname = 'public' AND s.relkind = 'S' AND NOT has_sequence_privilege(current_user, s.oid, 'USAGE')))::int AS sequences,
        (SELECT count(*) FROM public.migrations)::int AS applied")->fetch();
    $r = null;
    $applied = (int) $ok['applied'];
    unset($ok['applied']);
    if ($applied < 1 || in_array(0, array_map('intval', $ok), true)
        || artisan($childEnv, ROLE_APP, $appPw) !== 0) {   // the web entrypoint's own step: must be a no-op
        refuse('runtime grants or schema not ready');
    }
    echo "PNEU_MIGRATIONS_AND_GRANTS_OK applied={$applied}\n";
} catch (Throwable $err) {
    if (isset($c) && $c instanceof PDO && $c->inTransaction()) {
        $c->rollBack();
    }
    $msg = $err->getMessage();
    fwrite(STDERR, 'PNEU_BOOTSTRAP_REFUSED: '.(in_array($msg, KNOWN, true) ? $msg : 'database or startup operation failed (details suppressed)')."\n");
    exit(1);
}
