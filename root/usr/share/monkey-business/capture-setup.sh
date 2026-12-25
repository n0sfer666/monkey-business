#!/bin/sh
set -u

HANDLER=${MB_CAPTURE_HANDLER:-/usr/share/monkey-business/capture.uc}
PLUGIN=${MB_CAPTURE_PLUGIN:-/usr/lib/uhttpd_ucode.so}
HOME_DIR=${MB_CAPTURE_HOME:-/usr/share/monkey-business/capture-www}
PORT=8099
SECTION=uhttpd.mb_capture

unregister() {
	if uci -q get "$SECTION" >/dev/null; then
		uci -q delete "$SECTION"
		uci commit uhttpd
	fi
	return 1
}

register() {
	[ -f "$PLUGIN" ] && [ -f "$HANDLER" ] || unregister || return 1
	ucode -T "$HANDLER" >/dev/null 2>&1 || unregister || return 1
	mkdir -p "$HOME_DIR" || return 1
	uci -q batch <<EOF
set $SECTION=uhttpd
delete $SECTION.listen_http
add_list $SECTION.listen_http=0.0.0.0:$PORT
add_list $SECTION.listen_http=[::]:$PORT
set $SECTION.home=$HOME_DIR
set $SECTION.no_dirlists=1
set $SECTION.rfc1918_filter=1
set $SECTION.max_requests=4
set $SECTION.script_timeout=10
set $SECTION.network_timeout=10
delete $SECTION.ucode_prefix
add_list $SECTION.ucode_prefix=/mb-capture=$HANDLER
EOF
	uci commit uhttpd
}

apply() {
	register
	rc=$?
	ubus call service delete '{"name":"uhttpd","instance":"mb_capture"}' >/dev/null 2>&1
	/etc/init.d/uhttpd reload >/dev/null 2>&1
	return "$rc"
}

case "${1:-}" in
	register) register ;;
	apply) apply ;;
	*) echo "usage: $0 register|apply" >&2; exit 2 ;;
esac
