#!/bin/sh
set -u

MODULE=uhttpd-mod-ucode
HINT="apk update && apk add -u uhttpd uhttpd-mod-ubus $MODULE"

installed_version() {
	apk list -I "$1" 2>/dev/null | sed -n "s/^$1-\([^ ]*\) .*/\1/p" | head -n 1
}

available_versions() {
	apk search -e "$1" 2>/dev/null | sed -n "s/^$1-//p"
}

warn() {
	echo "   ! $MODULE: $1; owner capture stays unavailable (manual entry works)"
}

mismatch() {
	warn "$1 does not match uhttpd ${2:-?}"
	echo "     to enable it run: $HINT, then repeat the update"
	return 1
}

ensure() {
	command -v apk >/dev/null 2>&1 || return 0
	server=$(installed_version uhttpd)
	have=$(installed_version "$MODULE")
	if [ -n "$have" ]; then
		[ "$have" = "$server" ] || mismatch "$have" "$server"
		return
	fi
	versions=$(available_versions "$MODULE")
	if [ -z "$versions" ]; then
		warn "not in the package index (run apk update)"
		return 1
	fi
	printf '%s\n' "$versions" | grep -qxF "$server" || mismatch "$(printf '%s\n' "$versions" | head -n 1)" "$server" || return 1
	echo ">> installing $MODULE $server (owner capture endpoint, optional)"
	log=$(mktemp) || return 1
	if apk add "$MODULE=$server" > "$log" 2>&1 && apk add "$MODULE" >> "$log" 2>&1; then
		rm -f "$log"
		return 0
	fi
	warn "not installed"
	head -n 5 "$log" | sed 's/^/     /'
	rm -f "$log"
	return 1
}

case "${1:-}" in
	ensure) ensure ;;
	*) echo "usage: $0 ensure" >&2; exit 2 ;;
esac
