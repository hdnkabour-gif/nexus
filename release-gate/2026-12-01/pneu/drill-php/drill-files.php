<?php
// Synthetic files: one public file, one private (documents disk) file, and the receipt written by
// populate.php secured off the public disk by the app's own command. Nothing here is real customer data.
require __DIR__.'/_boot.php';
use Illuminate\Support\Facades\{Artisan, Storage};
Storage::disk('public')->put('synthetic/drill-public.txt', 'TEST-PUBLIC-'.bin2hex(random_bytes(16)));
Storage::disk('documents')->put('synthetic/drill-private.txt', 'TEST-PRIVATE-'.bin2hex(random_bytes(16)));
$code = Artisan::call('app:secure-receipts');
echo json_encode(['secure_receipts_exit' => $code]), "\n";
exit($code === 0 ? 0 : 1);
