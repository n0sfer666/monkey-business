#!/bin/sh
set -u
umask 077
export LC_ALL=C

collector=/usr/share/monkey-business/incident-log.uc
ucode "$collector" prepare 2>/dev/null
case "$?" in
	0) mode=live; set -- -f ;;
	10) mode=first; set -- -l 4096 -f ;;
	*) exit 1 ;;
esac

dir=$(mktemp -d /tmp/mb-runtime/incident-stream.XXXXXX) || exit 1
fifo=$dir/input
reader='' writer='' ticker=''
cleanup() {
	trap '' HUP INT TERM
	[ -z "$reader" ] || kill "$reader" 2>/dev/null || true
	[ -z "$ticker" ] || kill "$ticker" 2>/dev/null || true
	[ -z "$writer" ] || wait "$writer" 2>/dev/null || true
	[ -z "$reader" ] || wait "$reader" 2>/dev/null || true
	[ -z "$ticker" ] || wait "$ticker" 2>/dev/null || true
	rm -f "$fifo"
	rmdir "$dir"
}
trap 'exit 0' HUP INT TERM
trap cleanup EXIT
mkfifo -m 600 "$fifo" || exit 1
# A temporary O_RDWR descriptor lets each child open its own end without an open/stop race.
exec 3<>"$fifo"
ucode "$collector" "$mode" <"$fifo" 3>&- 2>/dev/null &
writer=$!
TZ=UTC0 logread "$@" >"$fifo" 3>&- 2>/dev/null &
reader=$!
(
	while kill -0 "$reader" 2>/dev/null; do
		sleep 1 1>/dev/null || exit 0
		printf '\036\n' || exit 0
	done
) >"$fifo" 3>&- &
ticker=$!
exec 3>&-
wait "$writer"
