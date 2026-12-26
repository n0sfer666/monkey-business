#!/bin/sh
set -u

SELF_DIR=$(dirname "$0")
ROOT=$(cd "$SELF_DIR/../.." && pwd)
SCRIPT="$ROOT/root/usr/share/monkey-business/capture-module.sh"
SHELL_BIN=$(command -v sh)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

NEW=2026.11.05~93b05e0b-r1
OLD=2026.06.16~7b1bec45-r1
HINT='apk update && apk add -u uhttpd uhttpd-mod-ubus uhttpd-mod-ucode'

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "  FAIL: $1: want '$3', got '$2'"; fi; }

mkdir -p "$T/bin" "$T/empty"
cat > "$T/bin/apk" <<'EOF'
#!/bin/sh
case "$1 $2" in
	"list -I")
		[ "$3" = uhttpd ] && echo "uhttpd-$MB_SERVER aarch64_generic {feeds/base/network/services/uhttpd} (ISC) [installed]"
		[ "$3" = uhttpd-mod-ucode ] && [ -n "$MB_HAVE" ] &&
			echo "uhttpd-mod-ucode-$MB_HAVE aarch64_generic {feeds/base/network/services/uhttpd} (ISC) [installed]"
		exit 0 ;;
	"search -e")
		for v in $MB_CANDIDATES; do echo "$3-$v"; done ;;
	add*)
		echo "apk add $2" >> "$MB_T/log"
		[ "$MB_ADD_RC" = 0 ] || echo "ERROR: unable to select packages"
		exit "$MB_ADD_RC" ;;
esac
EOF
chmod 755 "$T/bin/apk"

ensure() {
	: > "$T/log"
	PATH="$T/bin:$PATH" MB_T="$T" MB_SERVER="$1" MB_HAVE="$2" MB_CANDIDATES="$3" MB_ADD_RC="${4:-0}" \
		sh "$SCRIPT" ensure > "$T/out"
}

ensure "$NEW" '' "$NEW"
check "match.rc" "$?" 0
check "match.pinned" "$(cat "$T/log" | tr "\n" ";")" "apk add uhttpd-mod-ucode=$NEW;apk add uhttpd-mod-ucode;"

ensure "$OLD" '' "$NEW $OLD"
check "several.rc" "$?" 0
check "several.pinned" "$(cat "$T/log" | tr "\n" ";")" "apk add uhttpd-mod-ucode=$OLD;apk add uhttpd-mod-ucode;"

ensure "$OLD" '' "$NEW"
check "mismatch.rc" "$?" 1
check "mismatch.skipped" "$(cat "$T/log")" ""
check "mismatch.versions" "$(grep -c "$NEW does not match uhttpd $OLD" "$T/out")" 1
check "mismatch.hint" "$(grep -cF "$HINT" "$T/out")" 1

ensure "$NEW" "$NEW" "$NEW"
check "present.rc" "$?" 0
check "present.skipped" "$(cat "$T/log")" ""

ensure "$OLD" "$NEW" "$NEW"
check "present-mismatch.rc" "$?" 1
check "present-mismatch.skipped" "$(cat "$T/log")" ""
check "present-mismatch.hint" "$(grep -cF "$HINT" "$T/out")" 1

ensure "$NEW" '' ''
check "absent.rc" "$?" 1
check "absent.hint" "$(grep -c 'run apk update' "$T/out")" 1

ensure "$NEW" '' "$NEW" 1
check "add-failed.rc" "$?" 1
check "add-failed.reason" "$(grep -c '^     ERROR: unable to select packages$' "$T/out")" 1

PATH="$T/empty" "$SHELL_BIN" "$SCRIPT" ensure > "$T/out"
check "no-apk.rc" "$?" 0
check "no-apk.silent" "$(cat "$T/out")" ""

sh "$SCRIPT" bogus 2>/dev/null
check "usage.rc" "$?" 2

echo "capture_module_test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
