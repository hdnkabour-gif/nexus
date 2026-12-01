<?php
// Refuse an occupied or ambiguous forced-failure endpoint. Linux native Docker only.
$socket = @stream_socket_client('tcp://127.0.0.1:9', $errno, $error, 1);
if (is_resource($socket)) {
    fclose($socket);
    fwrite(STDERR, "REFUSED: forced-failure port is occupied\n");
    exit(2);
}
if ($errno !== 111) {
    fwrite(STDERR, "REFUSED: forced-failure endpoint did not return connection refused\n");
    exit(2);
}
