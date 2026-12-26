#!/bin/sh
# Device installer and updater: run the same local release checks and package builder.
# Installation only accepts a fresh target; use `make update` on a configured gateway.
#
#   MB_HOST=root@192.168.1.1 sh scripts/deploy.sh
#   MB_HOST=... MB_PORT=22 MB_PASS=secret sh scripts/deploy.sh
#   MB_HOST=... MB_SKIP_CHECKS=1 sh scripts/deploy.sh    # пропустить проверки (нет Docker под рукой)
set -eu

HOST="${MB_HOST:-}"
[ -n "$HOST" ] || { echo "не задан хост: make deploy|update HOST=root@<router-ip> (например HOST=root@192.168.1.1); при прямом запуске скрипта — MB_HOST=root@<router-ip>" >&2; exit 2; }
action="${1:-install}"
case "$action" in install|update) ;; *) exit 2 ;; esac

DEPLOY_CMD='sh scripts/deploy-vm.sh'
if [ "$action" = update ]; then
	echo '>> локальные проверки перед обновлением…'
	make lint check test-unit
else
	CHECK_CMD="${MB_CHECK_CMD:-make lint check test-unit}"
	DEPLOY_CMD="${MB_DEPLOY_CMD:-$DEPLOY_CMD}"
	if [ "${MB_SKIP_CHECKS:-0}" != 1 ]; then
		echo '>> локальные проверки перед установкой…'
		# shellcheck disable=SC2086
		$CHECK_CMD
	fi
fi

echo ">> ${action}: ${HOST}…"
# shellcheck disable=SC2086
MB_DEVICE_ACTION="$action" MB_VM_SSH_HOST="$HOST" MB_VM_SSH_PORT="${MB_PORT:-22}" MB_VM_SSH_PASS="${MB_PASS:-}" $DEPLOY_CMD
