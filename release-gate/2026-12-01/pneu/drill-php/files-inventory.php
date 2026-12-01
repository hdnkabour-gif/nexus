<?php
// Usage: php files-inventory.php source            -> SHA-256 of every file on the public and documents disks
//        php files-inventory.php restored <pub> <doc> -> SHA-256 of every file under the restored folders
require __DIR__.'/_boot.php';
use Illuminate\Support\Facades\Storage;
$walk = function (string $root): array {
    $out = [];
    if (! is_dir($root)) return $out;
    $it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($root, FilesystemIterator::SKIP_DOTS));
    foreach ($it as $f) if ($f->isFile()) $out[substr($f->getPathname(), strlen(rtrim($root, '/')) + 1)] = hash_file('sha256', $f->getPathname());
    ksort($out); return $out;
};
if (($argv[1] ?? '') === 'source') {
    $inv = [];
    foreach (['public', 'documents'] as $disk) {
        $inv[$disk] = [];
        foreach (Storage::disk($disk)->allFiles() as $p) {
            if (str_starts_with(basename($p), '.')) continue;   // .gitignore placeholders
            $inv[$disk][$p] = hash('sha256', Storage::disk($disk)->get($p));
        }
        ksort($inv[$disk]);
    }
} else {
    $inv = ['public' => array_filter($walk($argv[2]), fn ($k) => ! str_starts_with(basename($k), '.'), ARRAY_FILTER_USE_KEY),
            'documents' => array_filter($walk($argv[3]), fn ($k) => ! str_starts_with(basename($k), '.'), ARRAY_FILTER_USE_KEY)];
}
echo json_encode($inv), "\n";
