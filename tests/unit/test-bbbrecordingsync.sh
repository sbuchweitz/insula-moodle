#!/usr/bin/env bash
# Unit test for local_bbbrecordingsync's server_check::is_answer(): which
# getRecordings replies count as the server answering. Needs php only; the
# module's proxy_base is replaced by a stub.
#
# Run from the repository root: tests/unit/test-bbbrecordingsync.sh
set -uo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
php -d display_errors=stderr -- "$repo/plugins/local/bbbrecordingsync/classes/local/server_check.php" <<'PHP'
<?php
namespace mod_bigbluebuttonbn\local\proxy {
    abstract class proxy_base {
        protected static function fetch_endpoint_xml(string $action, array $data = []) {
            return null;
        }
    }
}
namespace {
    require $argv[1];
    use local_bbbrecordingsync\local\server_check;

    $cases = [
        // [label, reply, expected]
        ['BigBlueButton: none of these (empty <recordings/>)',
            '<response><returncode>SUCCESS</returncode><recordings/><messageKey>noRecordings</messageKey></response>', true],
        ['hosted service: none of these, no <recordings> element',
            '<response><returncode>SUCCESS</returncode><messageKey>noRecordings</messageKey><message>no recordings were found on this server</message></response>', true],
        ['a list of recordings',
            '<response><returncode>SUCCESS</returncode><recordings><recording><recordID>r1</recordID></recording></recordings></response>', true],
        ['FAILED, even with messageKey noRecordings',
            '<response><returncode>FAILED</returncode><messageKey>noRecordings</messageKey></response>', false],
        ['FAILED: checksum error',
            '<response><returncode>FAILED</returncode><messageKey>checksumError</messageKey></response>', false],
        ['SUCCESS without recordings or noRecordings',
            '<response><returncode>SUCCESS</returncode><messageKey>somethingElse</messageKey></response>', false],
        ['no reply (false)', false, false],
        ['no reply (null)', null, false],
        ['PHPUnit without a mock server (true)', true, false],
    ];
    $fail = 0;
    foreach ($cases as [$label, $reply, $expected]) {
        $xml = is_string($reply) ? simplexml_load_string($reply) : $reply;
        $got = server_check::is_answer($xml);
        printf("  %s %s\n", $got === $expected ? 'ok  ' : 'FAIL', $label);
        $fail += $got === $expected ? 0 : 1;
    }
    printf("\nbbbrecordingsync: %d passed, %d failed\n", count($cases) - $fail, $fail);
    exit($fail ? 1 : 0);
}
PHP
