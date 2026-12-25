#!/bin/sh
set -u

SELF_DIR=$(dirname "$0")
ROOT=$(cd "$SELF_DIR/../.." && pwd)
SCRIPT="$ROOT/root/usr/share/monkey-business/capture-setup.sh"
LIB=/usr/share/rpcd/ucode/lib/monkey-business
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

if ! mkdir -p "$LIB" 2>/dev/null; then
	echo "capture_setup_test: SKIP (no access to $LIB, run through make test-unit)"
	exit 0
fi
cp -R "$ROOT/src/." "$LIB/"

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "  FAIL: $1: want '$3', got '$2'"; fi; }

mkdir -p "$T/bin"
cat > "$T/bin/uci" <<'EOF'
#!/bin/sh
[ "$1" = -q ] && shift
case "$1" in
	get) [ -f "$MB_T/section" ] ;;
	delete) rm -f "$MB_T/section"; echo "delete $2" >> "$MB_T/log" ;;
	batch) cat >> "$MB_T/log"; : > "$MB_T/section" ;;
	commit) echo "commit $2" >> "$MB_T/log" ;;
esac
EOF
chmod 755 "$T/bin/uci"
: > "$T/plugin"
printf '{%%\nfunction (\n' > "$T/broken.uc"

run() {
	: > "$T/log"
	PATH="$T/bin:$PATH" MB_T="$T" MB_CAPTURE_PLUGIN="$1" MB_CAPTURE_HANDLER="$2" MB_CAPTURE_HOME="$T/www" \
		sh "$SCRIPT" register
}

run "$T/plugin" "$ROOT/root/usr/share/monkey-business/capture.uc"
check "register.rc" "$?" 0
check "register.prefix" "$(grep -c "^add_list uhttpd.mb_capture.ucode_prefix=/mb-capture=$ROOT/root/usr/share/monkey-business/capture.uc$" "$T/log")" 1
check "register.listen" "$(grep -c '^add_list uhttpd.mb_capture.listen_http=' "$T/log")" 2
check "register.port" "$(grep -c ':8099$' "$T/log")" 2
check "register.commit" "$(tail -n 1 "$T/log")" "commit uhttpd"
check "register.home" "$([ -d "$T/www" ] && echo yes)" yes
check "register.main untouched" "$(grep -c 'uhttpd\.main' "$T/log")" 0

run "$T/plugin" "$ROOT/root/usr/share/monkey-business/capture.uc"
check "rerun.idempotent" "$(grep -c '^delete uhttpd.mb_capture.ucode_prefix$' "$T/log")" 1

run "$T/missing" "$ROOT/root/usr/share/monkey-business/capture.uc"
check "no-plugin.rc" "$?" 1
check "no-plugin.removed" "$(cat "$T/log" | tr '\n' ';')" "delete uhttpd.mb_capture;commit uhttpd;"

run "$T/plugin" "$ROOT/root/usr/share/monkey-business/capture.uc"
run "$T/plugin" "$T/broken.uc"
check "broken.rc" "$?" 1
check "broken.removed" "$(cat "$T/log" | tr '\n' ';')" "delete uhttpd.mb_capture;commit uhttpd;"

run "$T/plugin" "$T/broken.uc"
check "absent.noop" "$(cat "$T/log")" ""

PATH="$T/bin:$PATH" sh "$SCRIPT" bogus 2>/dev/null
check "usage.rc" "$?" 2

echo "capture_setup_test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
