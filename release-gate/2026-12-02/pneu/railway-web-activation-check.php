<?php
// One-time production acceptance probe, no customer writes or secret output.
declare(strict_types=1);
use Illuminate\Support\Facades\{Artisan, DB, Event, Storage};
use Illuminate\Mail\Events\{MessageSending, MessageSent};

function check(bool $ok): void { if (!$ok) { throw new RuntimeException('gate refused'); } }
$stage = 'identity';
try {
    check(getenv('RAILWAY_SERVICE_ID') === '05b0690b-8607-44a6-bcbc-261a723bd954');
    check(getenv('RAILWAY_ENVIRONMENT_ID') === 'f6a45753-a880-4181-823b-9d6bae38669d');
    check(getenv('RAILWAY_VOLUME_MOUNT_PATH') === '/app/storage/app');
    check(getenv('APP_ENV') === 'production' && getenv('RUN_SCHEDULER') === 'false');
    check(getenv('APP_URL') === 'https://pneu-client-web-mouhim.up.railway.app');
    check(getenv('DB_HOST') === 'pneu-client-db.railway.internal' && getenv('DB_USERNAME') === 'pneu_app');
    $stage = 'single-use-lock';
    $lock = '/app/storage/app/.pneu-mail-test-20261202-641dcf1';
    if (is_dir($lock)) { echo "PNEU_TEST_ALREADY_ATTEMPTED\n"; exit(0); }
    check(@mkdir($lock, 0700));
    $stage = 'bootstrap';
    chdir('/app');
    require '/app/vendor/autoload.php';
    $app = require '/app/bootstrap/app.php';
    $app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
    $stage = 'db-and-config';
    $db = DB::selectOne('select current_user as role, current_setting(\'server_version_num\')::int as version');
    check($db->role === 'pneu_app' && (int)$db->version >= 180000 && (int)$db->version < 190000);
    check(DB::table('migrations')->count() === 34);
    check(app(App\Support\MailAlertReadiness::class)->problem() === null);
    check(app(App\Support\DocumentStorageGuard::class)->problem() === null);
    check(Artisan::call('app:go-live-audit', ['--no-ansi'=>true]) === 0);
    check(str_contains(Artisan::output(), 'Backup alert e-mail: PASS'));
    check(config('backup.monitor_backups.0.name') === 'pneu-mouhim');
    check(count(config('backup.monitor_backups')) === 1);
    check(config('backup.monitor_backups.0.disks') === ['backups']);
    check(config('filesystems.disks.backups.bucket') === 'mouhim-client-backups');
    check(!str_contains(strtolower((string)config('filesystems.disks.backups.root')), 'drill'));
    check(strlen((string)config('backup.backup.password')) >= 16);
    $stage = 'r2';
    $disk = Storage::disk('backups');
    $prefix = 'activation-evidence/pneu-20261202-641dcf1/';
    check(!$disk->exists($prefix.'PRECHECK.json') && !$disk->exists($prefix.'RESULT.json'));
    check(count($disk->files('pneu-mouhim')) === 0);
    $write = static function(string $name, array $data) use ($disk, $prefix): void {
        $body = json_encode($data, JSON_THROW_ON_ERROR);
        check($disk->put($prefix.$name, $body) && $disk->get($prefix.$name) === $body);
    };
    $write('PRECHECK.json', ['kind'=>'pneu-web-activation-v1','at'=>gmdate('c'),'revision'=>'641dcf1','migrations'=>34,'runtime_role'=>'pneu_app','mail_config'=>'pass','private_storage'=>'pass','r2_roundtrip'=>'verified-by-readback','nonce'=>bin2hex(random_bytes(16))]);
    $stage = 'single-mail';
    $attempts = 0; $messageId = null; $recipient = strtolower(trim((string)config('mouhim.backup.notify_email')));
    Event::listen(MessageSending::class, static function($event) use (&$attempts, $recipient) {
        $m = $event->message; $to = $m->getTo();
        if ($attempts !== 0 || count($to) !== 1 || strtolower($to[0]->getAddress()) !== $recipient || count($m->getCc()) || count($m->getBcc())) { return false; }
        $attempts++; return null;
    });
    Event::listen(MessageSent::class, static function($event) use (&$messageId): void {
        $id = $event->sent->getSymfonySentMessage()->getMessageId();
        if (is_string($id) && trim($id) !== '') { $messageId = $id; }
    });
    $exit = null;
    try { $exit = Artisan::call('backup:monitor', ['--no-ansi'=>true]); } catch (Throwable) { /* uncertain, never retry */ }
    $write('RESULT.json', ['kind'=>'pneu-web-activation-v1','at'=>gmdate('c'),'attempts'=>$attempts,'accepted'=>$attempts===1 && $messageId!==null,'message_id'=>$messageId,'monitor_exit'=>$exit,'delivery'=>'unverified']);
    echo "PNEU_TEST_RECORDED\n";
} catch (Throwable) { echo 'PNEU_TEST_BLOCKED: '.$stage."\n"; exit(1); }
