<?php
// Usage: php archive-check.php <drill-prefix> [snapshot|check <snapshot.json>]
//   snapshot: names, sizes and modification times of every object OUTSIDE the drill prefix
//   check   : the drill prefix holds >= 1 archive whose every entry is encrypted, and nothing outside
//             the prefix changed. Prints counts only (no object content, no credential).
require __DIR__.'/_boot.php';
use Illuminate\Support\Facades\Storage;
[$prefix, $mode] = [rtrim($argv[1] ?? '', '/').'/', $argv[2] ?? 'check'];
if ($prefix === '/' || ! str_starts_with($prefix, 'drill-')) { fwrite(STDERR, "REFUSED: prefix must be drill-<run>/\n"); exit(2); }
$bucket = Storage::build([...config('filesystems.disks.backups'), 'root' => '']);
$outside = [];
foreach ($bucket->allFiles() as $key) {
    if (str_starts_with($key, $prefix)) continue;
    $outside[$key] = $bucket->size($key).'@'.$bucket->lastModified($key);
}
ksort($outside);
$fingerprint = hash('sha256', json_encode($outside));
if ($mode === 'snapshot') { echo json_encode(['outside_objects' => count($outside), 'outside_sha256' => $fingerprint]), "\n"; exit(0); }
$before = json_decode((string) file_get_contents($argv[3] ?? ''), true) ?: [];
$zips = array_values(array_filter($bucket->allFiles(rtrim($prefix, '/')), fn ($k) => str_ends_with($k, '.zip')));
$entries = 0; $encrypted = 0;
foreach ($zips as $key) {
    $tmp = tempnam(sys_get_temp_dir(), 'drill'); file_put_contents($tmp, $bucket->get($key));
    $zip = new ZipArchive; if ($zip->open($tmp) !== true) { fwrite(STDERR, "unreadable archive\n"); exit(1); }
    for ($i = 0; $i < $zip->numFiles; $i++) {            // directory entries hold no data (same rule as drill.sh)
        $s = $zip->statIndex($i); if (str_ends_with($s['name'], '/')) continue;
        $entries++; if (($s['encryption_method'] ?? 0) !== 0) $encrypted++;
    }
    $zip->close(); unlink($tmp);
}
echo json_encode(['archives_in_prefix' => count($zips), 'entries' => $entries, 'encrypted_entries' => $encrypted,
    'outside_unchanged' => ($before['outside_sha256'] ?? null) === $fingerprint, 'outside_objects' => count($outside)]), "\n";
