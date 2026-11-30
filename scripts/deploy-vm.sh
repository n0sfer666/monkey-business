#!/bin/sh
# Раскладка проекта по реальным путям в dev-VM (или на устройстве) + рантайм-зависимости
# + перезапуск rpcd + проверка, что ubus-объект поднялся.
#
# Окружение:
#   MB_VM_SSH_PORT (2222)  MB_VM_SSH_HOST (root@localhost)
#   MB_VM_SSH_PASS — пароль для неинтерактивного входа (нужен sshpass). Пусто => спросит пароль.
#   MB_HTTP_PORT (8090) — порт LuCI для подсказки (актуален для localhost/dev-VM с пробросом QEMU).
#   MB_LUCI_URL — переопределить итоговую ссылку LuCI явно (иначе выводится из MB_VM_SSH_HOST).
#   MB_PO2LMO — путь к штатному компилятору LuCI (по умолчанию po2lmo из PATH).
#   MB_CLOCK_CC — Linux/aarch64 compiler (default aarch64-linux-musl-gcc).
#   MB_CLOCK_BIN — optional prebuilt Linux/aarch64 incident clock helper.
set -eu

PORT="${MB_VM_SSH_PORT:-2222}"
HOST="${MB_VM_SSH_HOST:-root@localhost}"
PASS="${MB_VM_SSH_PASS:-}"
HTTP_PORT="${MB_HTTP_PORT:-8090}"
action="${MB_DEVICE_ACTION:-dev}"
diagnostics="${MB_UPDATE_DIAGNOSTICS:-}"
case "$action" in dev|install|update) ;; *) exit 2 ;; esac
case "$diagnostics" in ''|1) ;; *) echo 'DIAGNOSTICS must be empty or 1' >&2; exit 2 ;; esac
SSH_OPTS="-o ConnectTimeout=6 -o StrictHostKeyChecking=yes"
case "$action:$HOST" in
	dev:root@localhost|dev:root@127.0.0.1)
		SSH_OPTS="-o ConnectTimeout=6 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null" ;;
	dev:*) echo 'deploy-vm.sh without a device action accepts loopback VMs only' >&2; exit 2 ;;
esac
if [ "$action" = update ]; then
	[ -z "$PASS" ] || { echo 'Update requires an SSH key, not MB_PASS' >&2; exit 2; }
	SSH_OPTS="$SSH_OPTS -o BatchMode=yes -o PreferredAuthentications=publickey"
fi

command -v ssh >/dev/null 2>&1 || { echo "ssh required" >&2; exit 1; }
PO2LMO="${MB_PO2LMO:-po2lmo}"
command -v "$PO2LMO" >/dev/null 2>&1 || {
	echo 'po2lmo is required to build the LuCI catalog (set MB_PO2LMO to the OpenWrt SDK host tool).' >&2
	exit 1
}

SSH="ssh"
SCP="scp"
if [ -n "$PASS" ]; then
	if command -v sshpass >/dev/null 2>&1; then
		# -e: пароль из env SSHPASS, не из argv (иначе виден в `ps` другим пользователям)
		SSHPASS="$PASS"; export SSHPASS
		SSH="sshpass -e ssh"
		SCP="sshpass -e scp"
	else
		echo "warn: MB_VM_SSH_PASS задан, но sshpass не найден — будет интерактивный ввод" >&2
	fi
fi

if [ "$action" = install ]; then
	# Reject a configured or partially installed gateway before any upload.
	# shellcheck disable=SC2086
	$SSH $SSH_OPTS -p "$PORT" "$HOST" '
		if [ -e /etc/config/monkey-business ] || [ -L /etc/config/monkey-business ] ||
		   [ -e /usr/share/rpcd/ucode/monkey-business.uc ] || [ -L /usr/share/rpcd/ucode/monkey-business.uc ]; then
			echo "Monkey Business is already installed; use make update HOST=..." >&2
			exit 2
		fi'
fi

# раскрываются в удалённую shell-строку под root -> допускаем только 0/1 (без инъекции)
RESPAWN="${MB_UBUS_RESPAWN:-0}"
case "$RESPAWN" in 0|1) ;; *) RESPAWN=0 ;; esac
ALLOW_MISSING="${MB_ALLOW_MISSING:-0}"
case "$ALLOW_MISSING" in 0|1) ;; *) ALLOW_MISSING=0 ;; esac

stage=$(mktemp -d)
tarball=$(mktemp)
remote_stage=''
cleanup() {
 rm -rf "$stage" "$tarball"
 if [ -n "$remote_stage" ]; then
  # shellcheck disable=SC2086
  $SSH $SSH_OPTS -p "$PORT" "$HOST" "rm -rf '$remote_stage'" >/dev/null 2>&1 || true
 fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

echo ">> assembling install layout"

# портируемо (BSD install на macOS не знает -D): mkdir -p + cp
cpf() { mkdir -p "$(dirname "$2")"; cp "$1" "$2"; }

# rpcd-плагин + библиотека (src/ -> lib/monkey-business/, чтобы резолвились импорты плагина)
cpf root/usr/share/rpcd/ucode/monkey-business.uc "$stage/usr/share/rpcd/ucode/monkey-business.uc"
mkdir -p "$stage/usr/share/rpcd/ucode/lib/monkey-business"
cp -R src/. "$stage/usr/share/rpcd/ucode/lib/monkey-business/"

# UCI-конфиг + procd init
cpf root/etc/config/monkey-business "$stage/etc/config/monkey-business"
cpf root/etc/init.d/monkey-business "$stage/etc/init.d/monkey-business"
chmod 755 "$stage/etc/init.d/monkey-business"
cpf root/etc/init.d/monkey-business-dns "$stage/etc/init.d/monkey-business-dns"
chmod 755 "$stage/etc/init.d/monkey-business-dns"
cpf root/etc/init.d/monkey-business-observer "$stage/etc/init.d/monkey-business-observer"
chmod 755 "$stage/etc/init.d/monkey-business-observer"
chmod 600 "$stage/etc/config/monkey-business"

# Shared guard/reconciliation helpers. Installation remains an explicitly invoked action.
for helper in diagnostic-guard.sh engine-run.sh guard-setup.uc reconcile.uc private.sh private-state.uc runtime-option.uc \
	startup-ready.uc stopped.uc availability-daemon.uc observer-daemon.uc recovery-daemon.uc recovery-action.uc \
	corporate-dns-daemon.uc corporate-refresh-daemon.uc health-round.uc leak-round.uc exit-one.uc job-engine.sh job-node.uc https-one.uc; do
	cpf "root/usr/share/monkey-business/$helper" "$stage/usr/share/monkey-business/$helper"
done
chmod 755 "$stage/usr/share/monkey-business/diagnostic-guard.sh" "$stage/usr/share/monkey-business/engine-run.sh" "$stage/usr/share/monkey-business/job-engine.sh"

# firewall-скрипты + geo-апдейтер
mkdir -p "$stage/usr/share/monkey-business/firewall"
cp scripts/firewall/apply.sh scripts/firewall/flush.sh "$stage/usr/share/monkey-business/firewall/"
chmod 755 "$stage/usr/share/monkey-business/firewall/"*.sh
cpf root/usr/share/monkey-business/fetch.sh "$stage/usr/share/monkey-business/fetch.sh"
chmod 644 "$stage/usr/share/monkey-business/fetch.sh"
cpf root/usr/share/monkey-business/geo.sh "$stage/usr/share/monkey-business/geo.sh"
chmod 755 "$stage/usr/share/monkey-business/geo.sh"
cpf root/usr/share/monkey-business/ruset.sh "$stage/usr/share/monkey-business/ruset.sh"
chmod 755 "$stage/usr/share/monkey-business/ruset.sh"
cpf root/usr/share/monkey-business/hysteria.sh "$stage/usr/share/monkey-business/hysteria.sh"
chmod 755 "$stage/usr/share/monkey-business/hysteria.sh"
cpf root/usr/share/monkey-business/hysum.sh "$stage/usr/share/monkey-business/hysum.sh"
chmod 644 "$stage/usr/share/monkey-business/hysum.sh"
# Библиотеки идут ПЕРЕД watchdog.sh: он сорсит их все, а cron тикает и во время заливки —
# новый watchdog рядом со старым набором библиотек падал бы молча.
# Самостоятельно не исполняются -> 644.
cpf root/usr/share/monkey-business/probes.sh "$stage/usr/share/monkey-business/probes.sh"
chmod 644 "$stage/usr/share/monkey-business/probes.sh"
cpf root/usr/share/monkey-business/recovery.sh "$stage/usr/share/monkey-business/recovery.sh"
chmod 644 "$stage/usr/share/monkey-business/recovery.sh"
cpf root/usr/share/monkey-business/phases.sh "$stage/usr/share/monkey-business/phases.sh"
chmod 644 "$stage/usr/share/monkey-business/phases.sh"
cpf root/usr/share/monkey-business/wdlock.sh "$stage/usr/share/monkey-business/wdlock.sh"
chmod 644 "$stage/usr/share/monkey-business/wdlock.sh"
cpf root/usr/share/monkey-business/watchdog.sh "$stage/usr/share/monkey-business/watchdog.sh"
chmod 755 "$stage/usr/share/monkey-business/watchdog.sh"
cpf root/usr/share/monkey-business/boothealth.sh "$stage/usr/share/monkey-business/boothealth.sh"
chmod 755 "$stage/usr/share/monkey-business/boothealth.sh"
cpf root/usr/share/monkey-business/nicwatch.sh "$stage/usr/share/monkey-business/nicwatch.sh"
chmod 755 "$stage/usr/share/monkey-business/nicwatch.sh"
cpf root/usr/share/monkey-business/nicfw.sh "$stage/usr/share/monkey-business/nicfw.sh"
chmod 755 "$stage/usr/share/monkey-business/nicfw.sh"
cpf root/usr/share/monkey-business/subupdate.sh "$stage/usr/share/monkey-business/subupdate.sh"
chmod 755 "$stage/usr/share/monkey-business/subupdate.sh"
cpf root/usr/share/monkey-business/firmware/rtl8153b-2.fw \
	"$stage/usr/share/monkey-business/firmware/rtl8153b-2.fw"
chmod 644 "$stage/usr/share/monkey-business/firmware/rtl8153b-2.fw"
cpf root/etc/init.d/mb-boothealth "$stage/etc/init.d/mb-boothealth"
chmod 755 "$stage/etc/init.d/mb-boothealth"
cpf root/etc/init.d/mb-incident-log "$stage/etc/init.d/mb-incident-log"
cpf root/etc/hotplug.d/iface/95-mb-incident-log "$stage/etc/hotplug.d/iface/95-mb-incident-log"
cpf root/usr/share/monkey-business/incident-log.uc "$stage/usr/share/monkey-business/incident-log.uc"
cpf root/usr/share/monkey-business/incident-log-stream.sh "$stage/usr/share/monkey-business/incident-log-stream.sh"
clock_helper="$stage/usr/share/monkey-business/mb-incident-clock"
if [ -n "${MB_CLOCK_BIN:-}" ]; then
	cp "$MB_CLOCK_BIN" "$clock_helper"
else
	clock_cc="${MB_CLOCK_CC:-aarch64-linux-musl-gcc}"
	command -v "$clock_cc" >/dev/null 2>&1 || {
		echo 'Linux/aarch64 compiler required for the incident clock (set MB_CLOCK_CC or MB_CLOCK_BIN).' >&2
		exit 1
	}
	"$clock_cc" -std=c11 -D_POSIX_C_SOURCE=200809L -O2 -static -s scripts/incident-clock.c -o "$clock_helper"
fi
chmod 755 "$stage/etc/init.d/mb-incident-log" "$stage/etc/hotplug.d/iface/95-mb-incident-log" \
	"$clock_helper" \
	"$stage/usr/share/monkey-business/incident-log-stream.sh"

# LuCI views + menu + acl
mkdir -p "$stage/www/luci-static/resources/view/monkey-business"
cp -R luci/htdocs/luci-static/resources/view/monkey-business/. \
	"$stage/www/luci-static/resources/view/monkey-business/"
cpf luci/root/usr/share/luci/menu.d/luci-app-monkey-business.json \
	"$stage/usr/share/luci/menu.d/luci-app-monkey-business.json"
cpf luci/root/usr/share/rpcd/acl.d/luci-app-monkey-business.json \
	"$stage/usr/share/rpcd/acl.d/luci-app-monkey-business.json"
mkdir -p "$stage/usr/lib/lua/luci/i18n"
lmo="$stage/usr/lib/lua/luci/i18n/monkey-business.ru.lmo"
"$PO2LMO" luci/po/ru/monkey-business.po "$lmo"
[ -s "$lmo" ] || { echo 'po2lmo did not produce the Russian LuCI catalog' >&2; exit 1; }
chmod 644 "$lmo"

# COPYFILE_DISABLE=1: macOS tar иначе кладёт AppleDouble-файлы '._*' (resource forks).
# rpcd-mod-ucode пытается компилировать '._monkey-business.uc' -> syntax error и может подвесить
# ubusd при рестарте. Плюс исключаем .DS_Store.
#
# В архиве НЕ должно быть записи './': mktemp -d создаёт корень стейджа с 0700 и локальным uid,
# а `tar -C /` на той стороне применил бы это к САМОМУ '/'. Корень 0700 root:501 переживает ребут,
# и любой демон, сбрасывающий привилегии (dnsmasq -> DHCP/DNS для LAN), перестаёт проходить по
# пути — роутер поднимается «без сети». Поэтому архивируем верхние каталоги поимённо, а список
# сверяем со стейджем, чтобы новый top-level каталог не потерялся молча.
chmod 755 "$stage"
for top in "$stage"/*; do
	case "${top##*/}" in
		etc|usr|www) ;;
		*) echo "!! неожиданный каталог в стейдже: ${top##*/} — добавь его в tar" >&2; exit 1 ;;
	esac
done
if [ "$action" = update ]; then
	rm "$stage/etc/config/monkey-business"
	rmdir "$stage/etc/config"
	if [ -n "$(find "$stage" ! -type f ! -type d -print)" ]; then
		echo 'Unexpected non-regular path in the update package' >&2
		exit 1
	fi
fi
COPYFILE_DISABLE=1 tar --exclude '.DS_Store' --exclude '._*' -C "$stage" -czf "$tarball" ./etc ./usr ./www

# The only remote cleanup target comes from this validated mktemp result.
# shellcheck disable=SC2086
remote_stage=$($SSH $SSH_OPTS -p "$PORT" "$HOST" 'umask 077; mktemp -d /tmp/mb-deploy.XXXXXXXXXX')
case "$remote_stage" in
 /tmp/mb-deploy.??????????) ;;
 *) echo "invalid remote staging directory" >&2; remote_stage=''; exit 1 ;;
esac
suffix=${remote_stage#/tmp/mb-deploy.}
case "$suffix" in *[!a-zA-Z0-9]*) remote_stage=''; exit 1 ;; esac

echo ">> copying to $HOST:$PORT"
# shellcheck disable=SC2086
$SCP -O $SSH_OPTS -P "$PORT" "$tarball" "$HOST:$remote_stage/archive.tgz"

if [ "$action" = update ]; then
	unpack_kib=$(du -sk "$stage" | awk '{print $1}')
	update_stage=$remote_stage
	# The remote transaction owns the backup; local cleanup cannot discard it
	# after a disconnect or a failed rollback.
	remote_stage=''
	# shellcheck disable=SC2086
	if $SSH $SSH_OPTS -p "$PORT" "$HOST" "sh -s -- '$update_stage' '$diagnostics' '$unpack_kib'" < scripts/update-remote.sh; then
		exit 0
	else
		rc=$?
		echo "Update failed. Recovery data, if retained, is under $update_stage on $HOST." >&2
		exit "$rc"
	fi
fi

echo ">> installing files + runtime deps + reloading rpcd"
# MB_RESPAWN передаётся в удалённый шелл (значение раскрывается ЛОКАЛЬНО), сам скрипт — через
# stdin-heredoc <<'REMOTE' (без локального раскрытия $ внутри).
# shellcheck disable=SC2086
$SSH $SSH_OPTS -p "$PORT" "$HOST" "MB_REMOTE_STAGE='$remote_stage' MB_DEVICE_ACTION='$action' MB_RESPAWN='$RESPAWN' MB_ALLOW_MISSING='$ALLOW_MISSING' sh -s" <<'REMOTE'
	set -e
 umask 077
 case "$MB_REMOTE_STAGE" in /tmp/mb-deploy.??????????) ;; *) exit 1 ;; esac
 suffix=${MB_REMOTE_STAGE#/tmp/mb-deploy.}
 case "$suffix" in *[!a-zA-Z0-9]*) exit 1 ;; esac
 [ -d "$MB_REMOTE_STAGE" ] && [ ! -L "$MB_REMOTE_STAGE" ] || exit 1
 # Bootstrap must work before ucode/stat packages are installed. The path is
 # validated ASCII; numeric ls metadata checks owner and exact directory mode.
 # shellcheck disable=SC2046
 set -- $(LC_ALL=C ls -ldn "$MB_REMOTE_STAGE")
 [ "$#" -ge 4 ] && [ "$1" = drwx------ ] && [ "$3" = 0 ] || exit 1
 install_lock=''
 cleanup_install() {
	rm -rf "$MB_REMOTE_STAGE"
	if [ -n "$install_lock" ]; then rmdir "$install_lock"; fi
 }
 trap cleanup_install EXIT
 trap 'exit 130' INT
 trap 'exit 143' TERM
 trap 'exit 129' HUP
 if [ "$MB_DEVICE_ACTION" = install ]; then
	mkdir /tmp/mb-first-install.lock || { echo 'Another installation is running' >&2; exit 2; }
	install_lock=/tmp/mb-first-install.lock
	if [ -e /etc/config/monkey-business ] || [ -L /etc/config/monkey-business ] ||
	   [ -e /usr/share/rpcd/ucode/monkey-business.uc ] || [ -L /usr/share/rpcd/ucode/monkey-business.uc ]; then
		echo 'An installation already exists; use make update for configured gateways.' >&2
		exit 2
	fi
 fi
	# сохранить пользовательский UCI-конфиг (url/серверы/выбор) между деплоями — как conffile
 tar -tzf "$MB_REMOTE_STAGE/archive.tgz" >/dev/null
	# Рантайм-зависимости (идемпотентно). REQUIRED — без них система нерабочая, деплой ПАДАЕТ:
	# молча отдать роутер без xray/tproxy хуже, чем не задеплоить вовсе. curl тоже REQUIRED:
	# probes.sh/watchdog/failover и socks-фолбэк fetch.sh умеют ТОЛЬКО его — без curl пробы
	# всегда падают и watchdog зациклится на reconnect/failover.
	REQUIRED="ucode-mod-uci ucode-mod-fs rpcd-mod-ucode xray-core kmod-nft-tproxy kmod-nft-socket ucode-mod-socket coreutils-timeout conntrack curl flock"

	if command -v apk >/dev/null 2>&1; then PM=apk
	elif command -v opkg >/dev/null 2>&1; then PM=opkg
	else PM=""; echo ">> warn: ни apk, ни opkg не найдены — проверь рантайм-зависимости вручную"
	fi

	pkg_have() {
		case "$PM" in
			apk)  apk info -e "$1" >/dev/null 2>&1 ;;
			opkg) opkg list-installed 2>/dev/null | grep -q "^$1 " ;;
			*)    return 0 ;;
		esac
	}
	# вывод в файл, а не в /dev/null: причина отказа (нет репо / конфликт / нет места) нужна
	# на месте — иначе деплой печатает голое «установка не удалась» и диагностировать нечем
	pkg_add() {
		case "$PM" in
			apk)  apk add "$1" >"$MB_REMOTE_STAGE/pkg.log" 2>&1 ;;
			opkg) opkg install "$1" >"$MB_REMOTE_STAGE/pkg.log" 2>&1 ;;
			*)    return 1 ;;
		esac
	}

	if [ -n "$PM" ]; then
		# Индекс обновляем ЯВНО: иначе apk тянет его на лету, и недоступность любого репозитория
		# (напр. kmods) роняет установку целиком — включая пакеты, доступные из других репо.
		echo ">> refreshing package index ($PM)"
		pkg_update() {
			case "$PM" in
				apk)  apk update >/dev/null 2>&1 ;;
				opkg) opkg update >/dev/null 2>&1 ;;
				*)    return 1 ;;
			esac
		}
		if ! pkg_update; then
			echo "   ! индекс не обновился — установка может не найти пакеты"
		fi

		# Ставим ПО ОДНОМУ: apk/opkg транзакционны, и один нерезолвимый пакет откатил бы всю
		# установку разом (так xray-core и не встал из-за битого kmods-индекса).
		for p in $REQUIRED; do
			if pkg_have "$p"; then continue; fi
			echo ">> installing $p"
			if ! pkg_add "$p"; then
				echo "   ! $p: установка не удалась"
				head -n 5 "$MB_REMOTE_STAGE/pkg.log" 2>/dev/null | while read -r l; do echo "     $l"; done
			fi
		done

		for p in $REQUIRED; do
			if ! pkg_have "$p"; then FAILED="${FAILED:-} $p"; fi
		done
		if [ -n "${FAILED:-}" ]; then
			echo "!! КРИТИЧНЫЕ ПАКЕТЫ НЕ УСТАНОВЛЕНЫ:$FAILED" >&2
			echo "!! без них monkey-business нерабочий (xray не стартует / нет TPROXY)." >&2
			echo "!! почини сеть/репозитории и повтори деплой; MB_ALLOW_MISSING=1 — продолжить как есть." >&2
			if [ "${MB_ALLOW_MISSING:-0}" != 1 ]; then exit 1; fi
		fi
	fi
	rm -rf /www/luci-static/resources/view/monkey-business
 if [ -e /etc/config/monkey-business ] || [ -L /etc/config/monkey-business ]; then
  [ -f /etc/config/monkey-business ] && [ ! -L /etc/config/monkey-business ] || exit 1
  # Never overwrite the original, even when extraction fails half way through.
  printf './etc/config/monkey-business\n' > "$MB_REMOTE_STAGE/excludes"
  tar -C / -X "$MB_REMOTE_STAGE/excludes" -xzf "$MB_REMOTE_STAGE/archive.tgz"
 else
  tar -C / -xzf "$MB_REMOTE_STAGE/archive.tgz"
 fi
	chmod 600 /etc/config/monkey-business
	# подчистить возможные macOS AppleDouble-остатки (BusyBox find без -delete, поэтому rm по glob)
	rm -f /usr/share/rpcd/ucode/._* /usr/share/rpcd/ucode/lib/monkey-business/._* 2>/dev/null || true
	# macOS tar сохраняет локальные uid/gid и режим НЕ только на наших файлах, но и на
	# каталогах-контейнерах, которые он создаёт по пути — включая корневой './' -> '/'.
	# Эти каталоги общесистемные, их нужно вернуть в 0755 root:root безусловно, иначе
	# после ребута демоны без привилегий не пройдут по пути и роутер встанет без LAN.
	for d in / /etc /etc/init.d /etc/config /etc/hotplug.d /etc/hotplug.d/iface /usr /usr/bin /usr/share \
	         /usr/lib /usr/lib/lua /usr/lib/lua/luci /usr/lib/lua/luci/i18n \
	         /usr/share/luci /usr/share/luci/menu.d \
	         /usr/share/rpcd /usr/share/rpcd/ucode /usr/share/rpcd/ucode/lib /usr/share/rpcd/acl.d \
	         /www /www/luci-static /www/luci-static/resources /www/luci-static/resources/view; do
		[ -d "$d" ] || continue
		chown root:root "$d" 2>/dev/null || true
		chmod 755 "$d" 2>/dev/null || true
	done

	# наши собственные пути — рекурсивно
	for d in /usr/share/rpcd/ucode/monkey-business.uc /usr/share/rpcd/ucode/lib/monkey-business \
	         /etc/config/monkey-business /etc/init.d/monkey-business /etc/init.d/mb-boothealth \
	         /etc/init.d/monkey-business-observer /etc/init.d/monkey-business-dns \
	         /etc/init.d/mb-incident-log /etc/hotplug.d/iface/95-mb-incident-log \
	         /usr/lib/lua/luci/i18n/monkey-business.ru.lmo \
	         /usr/share/monkey-business \
	         /www/luci-static/resources/view/monkey-business \
	         /usr/share/luci/menu.d/luci-app-monkey-business.json \
	         /usr/share/rpcd/acl.d/luci-app-monkey-business.json; do
		chown -R root:root "$d" 2>/dev/null || true
	done
	chmod 644 /usr/share/rpcd/ucode/monkey-business.uc
	chmod +x /etc/init.d/monkey-business /etc/init.d/mb-boothealth \
		/usr/share/monkey-business/firewall/*.sh \
		/usr/share/monkey-business/watchdog.sh /usr/share/monkey-business/boothealth.sh \
		/usr/share/monkey-business/nicwatch.sh /usr/share/monkey-business/nicfw.sh \
		/usr/share/monkey-business/subupdate.sh
	rm -f "$MB_REMOTE_STAGE/archive.tgz" /tmp/luci-indexcache* 2>/dev/null || true
	touch -c /lib/apk/db/installed /usr/lib/opkg/status 2>/dev/null || true
	# распакованное должно дойти до карты ДО рестартов ниже: если rpcd подвесит ubusd и роутер
	# уедет в жёсткий сброс, недописанные файлы останутся обрезанными в журнале ext4.
	sync

	# boot-resilience: ранний init-хук (детект unclean/ro на загрузке, clean на стопе) + инициализация
	# маркера сейчас (мы успешно поднялись -> текущее состояние running, не ложный алярм на след. ребуте).
	/etc/init.d/mb-boothealth enable >/dev/null 2>&1 || true
	/usr/share/monkey-business/boothealth.sh boot >/dev/null 2>&1 || true

	# Автостарт: без enable в /etc/rc.d нет S95monkey-business, и после ребута туннель поднимал
	# только cron-watchdog — до минуты трафика LAN мимо VPN на каждой загрузке.
	/etc/init.d/monkey-business enable >/dev/null 2>&1 || true

	# Миграция активного сервера: uci.selected.server -> /etc/monkey-business/active. Деплой
	# сохраняет старый /etc/config, поэтому без переливки дашборд показал бы «Server: none»
	# БЕССРОЧНО: в фазе healthy watchdog не зовёт config_apply, и файл не появится, пока
	# пользователь сам не нажмёт Apply. Секцию после переливки убираем — её больше никто не читает.
	mkdir -p /etc/monkey-business
	OLD_SEL=$(uci -q get monkey-business.selected.server 2>/dev/null || echo '')
	if [ -n "$OLD_SEL" ] && [ ! -s /etc/monkey-business/active ]; then
		printf '%s\n' "$OLD_SEL" > /etc/monkey-business/active
	fi
	if uci -q get monkey-business.selected >/dev/null 2>&1; then
		uci -q delete monkey-business.selected || true
		uci -q commit monkey-business || true
	fi

	# Стоковый init пакета xray-core поднимает ЧУЖОЙ xray со своим конфигом: он жжёт CPU и
	# занимает 10808, на котором висят пробы и socks-фолбэк fetch.sh. Нам нужен только бинарник.
	if [ -x /etc/init.d/xray ]; then
		/etc/init.d/xray stop >/dev/null 2>&1 || true
		/etc/init.d/xray disable >/dev/null 2>&1 || true
	fi

	# cron: watchdog раз в минуту (сам гейтит частоту 60с/10мин по tmpfs) + nicwatch. Идемпотентно,
	# crond включаем.
	#
	# Строку `boothealth.sh beat` (sync + перезапись маркера раз в 5 минут) вычищаем АКТИВНО, а не
	# просто перестаём добавлять: на уже прошитых устройствах она осталась в /etc/crontabs/root и
	# продолжала бы жечь карту — 288 принудительных сбросов в сутки в одни и те же LBA.
	mkdir -p /etc/crontabs
	sed -i '\#monkey-business/boothealth\.sh#d' /etc/crontabs/root 2>/dev/null || true
	sed -i '\#monkey-business/watchdog\.sh#d' /etc/crontabs/root 2>/dev/null || true
	NW_LINE='* * * * * /usr/share/monkey-business/nicwatch.sh >/dev/null 2>&1'
	SU_LINE='* * * * * /usr/share/monkey-business/subupdate.sh >/dev/null 2>&1'
	grep -q 'monkey-business/nicwatch.sh' /etc/crontabs/root 2>/dev/null \
		|| printf '%s\n' "$NW_LINE" >> /etc/crontabs/root
	grep -q 'monkey-business/subupdate.sh' /etc/crontabs/root 2>/dev/null \
		|| printf '%s\n' "$SU_LINE" >> /etc/crontabs/root
	/etc/init.d/cron enable >/dev/null 2>&1 || true
	/etc/init.d/cron restart >/dev/null 2>&1 || true


	/etc/init.d/monkey-business-observer enable
	/etc/init.d/monkey-business-observer restart
	/etc/init.d/mb-incident-log enable
	/etc/init.d/mb-incident-log restart

	# Прошивка USB-сетевухи: OpenWrt везёт rtl8153b-2 v2, подвешивающую TX-очередь на R2S
	# (openwrt#22130). Скрипт сам решает, наше ли это железо, и идемпотентен.
	sh /usr/share/monkey-business/nicfw.sh apply || echo "   (nicfw failed — сетевуха останется на пакетной прошивке)"

	# geo-базы + RU-сет из коробки: без geoip.dat/geosite.dat правила geoip:ru/geosite:category-ru не
	# матчат -> direct ломается. Идемпотентно (geo.sh sha-skip).
	if [ ! -s /usr/share/xray/geoip.dat ] || [ ! -s /usr/share/xray/geosite.dat ]; then
		echo ">> downloading geo databases…"
		if ! sh /usr/share/monkey-business/geo.sh download; then
			echo "   ! geo download failed — direct-маршрутизация будет неполной; обнови из UI"
		fi
	fi
	echo ">> building RU direct-bypass set…"
	sh /usr/share/monkey-business/ruset.sh build || echo "   (ru-set build failed — direct-bypass falls back to xray)"

	# dev-VM: убить любые stale/detached rpcd (от прошлого respawn) -> ровно один свежий инстанс,
	# иначе старый rpcd держит в памяти прежний код и отвечает на ubus устаревшими данными.
	if [ "${MB_RESPAWN:-0}" = 1 ]; then
		killall rpcd 2>/dev/null || true
		sleep 1
	fi
	# тихий рестарт: "Failed to connect to ubus" из init-скрипта безвреден и сбивает с толку
	/etc/init.d/rpcd restart >/dev/null 2>&1 || true
	sleep 2

	# ubusd виснет при рестарте rpcd (жив, но не принимает соединения; openwrt#9492). Это случается
	# НЕ только в QEMU, но и на железе (race). Если ubus недоступен — пересоздаём ubusd свежим.
	# Срабатывает ТОЛЬКО при реально зависшем ubus (ретрай отсекает гонку рестарта), поэтому здоровую
	# систему не трогает (gate `! ubus list` = ubusd не отвечает вовсе). Форвардинг трафика от ubus
	# не зависит — клиенты сети не страдают.
	ubus list >/dev/null 2>&1 || sleep 2
	if ! ubus list >/dev/null 2>&1; then
		echo ">> ubus не отвечает (wedge openwrt#9492) — пересоздаю ubusd и перезапускаю сервисы..."
		killall rpcd 2>/dev/null || true
		killall ubusd 2>/dev/null || true
		sleep 1
		rm -f /var/run/ubus/ubus.sock 2>/dev/null || true
		start-stop-daemon -S -b -x /sbin/ubusd 2>/dev/null || setsid /sbin/ubusd </dev/null >/dev/null 2>&1 &
		sleep 2
		# На зависшем ubusd ВСЕ клиенты отвалились и авто-reconnect их объекты не вернул. procd (pid 1)
		# сам переподключается к свежему сокету и возвращает system/service; остальных перезапускаем
		# ЯВНО, иначе критичные объекты не вернутся: netifd -> network.interface (без него WAN-аренда
		# не применяется и шлюз остаётся без интернета), rpcd -> session/uci/luci (без него LuCI падает
		# на session=null), dnsmasq/odhcpd -> DNS/DHCP. network restart на том же LAN-IP established
		# ssh не рвёт (TCP переживает флап той же адресации).
		/etc/init.d/rpcd restart >/dev/null 2>&1 || setsid /sbin/rpcd </dev/null >/dev/null 2>&1 &
		/etc/init.d/network restart >/dev/null 2>&1 || true
		/etc/init.d/dnsmasq restart >/dev/null 2>&1 || true
		/etc/init.d/odhcpd restart >/dev/null 2>&1 || true
		/etc/init.d/uhttpd restart >/dev/null 2>&1 || true
		# ждём перерегистрации netifd ПОЛЛИНГОМ (на R2S медленнее): фиксированные 3с давали ложную
		# перезагрузку у ещё восстанавливающейся системы. Выходим сразу, как объект появился, до ~20с.
		i=0
		while [ "$i" -lt 20 ]; do
			ubus list 2>/dev/null | grep -q '^network\.interface$' && break
			sleep 1; i=$((i + 1))
		done
		# Последний рубеж: если ubus так и не отвечает или netifd не перерегистрировался — надёжно из
		# wedge на железе выводит только чистая перезагрузка. Делаем её ОТЛОЖЕННО и detached (setsid),
		# чтобы ssh успел вернуться и деплой не оборвался на полуслове; пользователь переподключается.
		if ! ubus list >/dev/null 2>&1 || ! ubus list 2>/dev/null | grep -q '^network\.interface$'; then
			echo "!! ubus/netifd не восстановились — роутер перезагрузится через 5с. Переподключись после ребута." >&2
			# sync перед reboot: ubusd в wedge часто утаскивает и procd-shutdown, ребут
			# вырождается в жёсткий сброс, и незакоммиченный журнал ext4 ломает следующую загрузку.
			setsid sh -c 'sleep 5; sync; sync; reboot' </dev/null >/dev/null 2>&1 &
		fi
	fi

	if ubus list 2>/dev/null | grep -q "^monkey-business$"; then
		echo ">> OK: ubus-объект monkey-business зарегистрирован"
	else
		echo ">> WARN: ubus-объект не поднялся. Диагностика: logread | grep -i ucode"
	fi

	# Если VPN сейчас ЗАПУЩЕН — перегенерировать конфиг свежим генератором и переприменить: деплой
	# обновляет код, но живой xray крутится со старым /etc/monkey-business/xray.json до config_apply
	# (обычный рестарт переиспользует старый конфиг). НЕ трогаем, если VPN выключен (не включаем сами).
	if ubus list 2>/dev/null | grep -q "^monkey-business$"; then
		if ubus call monkey-business status 2>/dev/null | grep -q '"running": *true'; then
			echo ">> VPN запущен — переприменяю конфиг новым генератором (config_apply)…"
			ubus call monkey-business config_apply 2>&1 | grep -oE '"(server|error)": *"[^"]*"' || true
		fi
	fi
REMOTE
# Ссылка на LuCI выводится из окружения: localhost (dev-VM, проброс QEMU) -> :$HTTP_PORT;
# реальный хост -> http://<host> (LuCI на :80). MB_LUCI_URL переопределяет явно.
LUCI_HOST="${HOST##*@}"
if [ -n "${MB_LUCI_URL:-}" ]; then
	LUCI_URL="$MB_LUCI_URL"
elif [ "$LUCI_HOST" = localhost ] || [ "$LUCI_HOST" = 127.0.0.1 ]; then
	LUCI_URL="http://localhost:$HTTP_PORT"
else
	LUCI_URL="http://$LUCI_HOST"
fi
echo ">> готово. LuCI: $LUCI_URL (root/root) -> Services -> monkey-business VPN"
