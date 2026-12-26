#!/bin/sh
set -u

code=$(sed -n "s/^const VERSION = '\([^']*\)';$/\1/p" src/runtime/version.uc)
log=$(sed -n 's/^## \([0-9][0-9.]*\)\( .*\)\{0,1\}$/\1/p' CHANGELOG.md | head -n 1)
if [ -z "$code" ] || [ "$code" != "$log" ]; then
	echo "VERSION MISMATCH: src/runtime/version.uc='$code' CHANGELOG.md='$log'"
	exit 1
fi
echo "version: ok ($code)"
