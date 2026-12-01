<?php
// Runs the REAL scheduled command `backup:run` in-process (as the scheduler's child would) and records
// what the mailer did: the provider message id when the e-mail is accepted, or the sanitized error.
// Prints JSON: exit code, accepted message ids (no content), and the mail error category if any.
require __DIR__.'/_boot.php';
use Illuminate\Mail\Events\MessageSent;
use Illuminate\Support\Facades\{Artisan, Event};
$sent = [];
Event::listen(MessageSent::class, function (MessageSent $e) use (&$sent) {
    $sent[] = ['message_id' => $e->sent->getMessageId(), 'subject' => $e->message->getSubject(),
        'to_count' => count($e->message->getTo())];
});
$out = ['exit' => null, 'accepted' => [], 'mail_error' => null];
try {
    $out['exit'] = Artisan::call('backup:run', ['--only-db' => true]);
} catch (Throwable $e) {
    $out['exit'] = 1;                                           // `php artisan` exits 1 on an uncaught error
    $out['mail_error'] = get_class($e).': '.$e->getMessage();   // sanitized by the Brevo transport
}
$out['accepted'] = $sent;
echo json_encode($out), "\n";
