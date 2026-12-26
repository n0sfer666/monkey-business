#!/bin/sh
set -u

SELF_DIR=$(dirname "$0")
ROOT=$(cd "$SELF_DIR/../.." && pwd)
LIB=/usr/share/rpcd/ucode/lib/monkey-business
T=$(mktemp -d)
trap 'rm -rf "$T" /tmp/mb-capture' EXIT

if ! mkdir -p "$LIB" 2>/dev/null; then
	echo "capture_handler_test: SKIP (no access to $LIB, run through make test-unit)"
	exit 0
fi
cp -R "$ROOT/src/." "$LIB/"

cat > "$T/run.uc" <<EOF
import { captureStore } from '$LIB/runtime/capture-store.uc';
let sent = [];
global.uhttpd = { send: function(s) { push(sent, s); } };
loadfile('$ROOT/root/usr/share/monkey-business/capture.uc', { raw_mode: false, lstrip_blocks: true, trim_blocks: true })();
let store = captureStore(), s = store.start('cfg1', time());
let hwid = '270DD26E-1A2B-4C3D-9E8F-0123456789AB';
function call(path, method, remote, headers) {
	handle_request({ PATH_INFO: path, REQUEST_METHOD: method, REMOTE_ADDR: remote, headers: headers });
	return split(pop(sent), '\r\n')[0];
}
print(join('|', [
	call('/' + s.token, 'GET', '8.8.8.8', { 'x-hwid': hwid }),
	call('/' + s.token, 'POST', '192.168.1.5', {}),
	call('/' + s.token, 'GET', '192.168.1.5', { 'user-agent': 'Happ' }),
	store.read(s.token).reject,
	call('/' + s.token, 'GET', '192.168.1.5', { URL: '/x', 'user-agent': 'Happ', 'x-hwid': hwid }),
	store.read(s.token).state,
	sprintf('%J', store.read(s.token).headers),
	call('/ffffffffffffffffffffffffffffffff', 'GET', '192.168.1.5', { 'x-hwid': hwid }),
	call(null, 'GET', '192.168.1.5', {}),
]), '\n');
EOF

got=$(ucode "$T/run.uc" 2>"$T/err")
want='Status: 404 Not Found|Status: 405 Method Not Allowed|Status: 200 OK|no_hwid|Status: 200 OK|captured|[ [ "user-agent", "Happ" ], [ "x-hwid", "270DD26E-1A2B-4C3D-9E8F-0123456789AB" ] ]|Status: 404 Not Found|Status: 404 Not Found'
if [ "$got" = "$want" ] && [ ! -s "$T/err" ]; then
	echo "capture_handler_test: 1 passed, 0 failed"
	exit 0
fi
echo "FAIL capture handler: want[$want] got[$got]"
cat "$T/err"
echo "capture_handler_test: 0 passed, 1 failed"
exit 1
