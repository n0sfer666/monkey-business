#!/bin/sh
set -eu

IMAGE=monkey-business-tools
CACHE=.make/tools
CLOCK_SRC=scripts/incident-clock.c

image() {
	sh scripts/docker-image.sh "$IMAGE" Dockerfile.tools
}

in_docker() {
	image
	mkdir -p "$CACHE"
	docker run --rm --label monkey-business.check=1 --platform linux/arm64 \
		--user "$(id -u):$(id -g)" -v "$PWD:/w" -w /w "$IMAGE" "$@"
}

dense_copy() {
	cat "$1" > "$2"
}

compile_clock() {
	cc="$1"
	out="$2"
	shift 2
	"$@" "$cc" -std=c11 -D_POSIX_C_SOURCE=200809L -O2 -static -s "$CLOCK_SRC" -o "$out"
}

lmo() {
	if [ -n "${MB_PO2LMO:-}" ]; then
		"$MB_PO2LMO" "$1" "$2"
		return
	fi
	if command -v po2lmo >/dev/null 2>&1; then
		po2lmo "$1" "$2"
		return
	fi
	in_docker po2lmo "$1" "$CACHE/catalog.lmo"
	dense_copy "$CACHE/catalog.lmo" "$2"
}

clock() {
	if [ -n "${MB_CLOCK_BIN:-}" ]; then
		dense_copy "$MB_CLOCK_BIN" "$1"
		return
	fi
	if [ -n "${MB_CLOCK_CC:-}" ]; then
		compile_clock "$MB_CLOCK_CC" "$1"
		return
	fi
	if command -v aarch64-linux-musl-gcc >/dev/null 2>&1; then
		compile_clock aarch64-linux-musl-gcc "$1"
		return
	fi
	bin="$CACHE/mb-incident-clock"
	if [ ! -s "$bin" ] || [ -n "$(find "$CLOCK_SRC" -newer "$bin")" ]; then
		compile_clock gcc "$bin" in_docker
	fi
	dense_copy "$bin" "$1"
}

case "${1:-}" in
	image) image ;;
	lmo) lmo "$2" "$3" ;;
	clock) clock "$2" ;;
	*) echo 'usage: tools.sh image | lmo <po> <out> | clock <out>' >&2; exit 2 ;;
esac
