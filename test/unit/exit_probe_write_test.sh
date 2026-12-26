#!/bin/sh
set -eu
directory=$(mktemp -d)
trap 'rmdir "$directory"' EXIT HUP INT TERM
# A root-owned private directory passes preflight, but the unprivileged writer
# cannot create the request. No real configuration or network is used.
MB_EXIT_WRITE_DIR="$directory" su nobody -s /bin/sh -c 'ucode -' <<'UC'
import { probeExit } from '/w/src/runtime/exit-probe.uc';
let result = probeExit({ runCapture: function() { die('unexpected request'); } }, false, null, getenv('MB_EXIT_WRITE_DIR'));
if (result.error != 'exit_probe_failed' || result.reason != 'write_failed' || result.stage != 'prepare')
 die(sprintf('unexpected write failure: %J', result));
print('PASS: request write failure has a distinct safe reason\n');
UC
