<?php
// Prints which proxy variables the container can see (names only, never values) and its no_proxy rule.
$names = ['HTTPS_PROXY', 'HTTP_PROXY', 'https_proxy', 'http_proxy', 'ALL_PROXY', 'all_proxy', 'FTP_PROXY', 'ftp_proxy'];
echo json_encode(['proxies_visible' => array_values(array_filter($names, fn ($n) => (string) getenv($n) !== '')),
    'no_proxy' => (string) getenv('no_proxy')]), "\n";
