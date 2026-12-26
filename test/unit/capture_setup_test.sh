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

cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
n=$(($(cat "$MB_T/probes" 2>/dev/null || echo 0) + 1))
echo "$n" > "$MB_T/probes"
printf '%s' "$(echo "$MB_HTTP" | cut -d' ' -f"$n")"
EOF
printf '#!/bin/sh\n' > "$T/bin/ubus"
cat > "$T/init" <<'EOF'
#!/bin/sh
echo "init $1" >> "$MB_T/log"
EOF
cat > "$T/module" <<'EOF'
#!/bin/sh
echo "module $1" >> "$MB_T/log"
exit "$MB_MODULE_RC"
EOF
chmod 755 "$T/bin/curl" "$T/bin/ubus" "$T/init" "$T/module"

apply() {
	: > "$T/log"
	rm -f "$T/probes"
	PATH="$T/bin:$PATH" MB_T="$T" MB_CAPTURE_PLUGIN="$T/plugin" MB_CAPTURE_HOME="$T/www" \
		MB_CAPTURE_HANDLER="$ROOT/root/usr/share/monkey-business/capture.uc" MB_CAPTURE_INIT="$T/init" \
		MB_CAPTURE_MODULE="$T/module" MB_MODULE_RC="$1" MB_CAPTURE_PROBES="$2" MB_HTTP="$3" \
		sh "$SCRIPT" apply > "$T/out"
}

apply 0 1 404
check "apply.ok.rc" "$?" 0
check "apply.ok.module" "$(head -n 1 "$T/log")" "module ensure"
check "apply.ok.reload" "$(grep -c '^init reload$' "$T/log")" 1
check "apply.ok.section" "$([ -f "$T/section" ] && echo kept)" kept

apply 1 1 404
check "apply.module-failed.rc" "$?" 1
check "apply.module-failed.removed" "$(grep -c '^delete uhttpd.mb_capture$' "$T/log")" 1
check "apply.module-failed.no probe" "$([ -f "$T/probes" ] && echo probed)" ""
check "apply.module-failed.reload" "$(grep -c '^init reload$' "$T/log")" 1

apply 0 2 "000 404"
check "apply.late.rc" "$?" 0
check "apply.late.probes" "$(cat "$T/probes")" 2
check "apply.late.section" "$([ -f "$T/section" ] && echo kept)" kept

apply 0 1 000
check "apply.dead.rc" "$?" 1
check "apply.dead.removed" "$(grep -c '^delete uhttpd.mb_capture$' "$T/log")" 1
check "apply.dead.reloaded" "$(grep -c '^init reload$' "$T/log")" 2
check "apply.dead.section" "$([ -f "$T/section" ] && echo kept)" ""
check "apply.dead.message" "$(grep -c 'did not start on :8099' "$T/out")" 1

PATH="$T/bin:$PATH" sh "$SCRIPT" bogus 2>/dev/null
check "usage.rc" "$?" 2

echo "capture_setup_test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
