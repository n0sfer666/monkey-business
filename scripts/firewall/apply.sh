#!/bin/sh
# TPROXY transparent-proxy firewall (nftables) + policy routing + kill-switch.
# Перехватывает TCP+UDP от LAN-клиентов в локальный tproxy-порт Xray.
# Приватные/локальные сети не перехватываются (direct).
#
# Kill-switch (fail-closed): прокси-трафик терминируется TPROXY в prerouting (уходит локально в
# Xray). Значит ЛЮБОЙ форвардимый LAN->non-private пакет = утечка мимо туннеля (Xray упал, дыра в
# правилах, не-TCP/UDP вроде ICMP). MB_KILL_SWITCH=1 дропает его в forward-хуке; =0 — fail-open
# (direct-фолбэк). Локальный direct идёт через Xray (OUTPUT), не LAN-forward, поэтому split не ломается.
#
# Параметры через окружение (дефолты — боевые):
#   MB_TPROXY_PORT (12345) MB_FWMARK (1) MB_RT_TABLE (100) MB_DNS_PORT (5300)
#   MB_LAN_IFACE (br-lan)  MB_KILL_SWITCH (1)  MB_NFT_COUNTER ("" | "counter" для тестов)
#
# DNS: клиентский :53 НЕ уходит под общий TPROXY (raw-UDP-53 через прокси не ходит), а редиректится
# на локальный DNS-инбаунд Xray (MB_DNS_PORT), где dns-модуль применяет сплит. Иначе DNS клиентов мёртв.
set -eu

PORT="${MB_TPROXY_PORT:-12345}"
CORP_PORT=12346
[ "$PORT" -ne "$CORP_PORT" ] || CORP_PORT=12347
MARK="${MB_FWMARK:-1}"
TABLE="${MB_RT_TABLE:-100}"
LAN="${MB_LAN_IFACE:-br-lan}"
KILL="${MB_KILL_SWITCH:-1}"
DNS_PORT="${MB_DNS_PORT:-5300}"
COUNTER="${MB_NFT_COUNTER:-}"
BYPASS="${MB_DIRECT_BYPASS:-1}"
RUSET_DIR="${MB_RUSET_DIR:-/usr/share/monkey-business}"
FORCE="${MB_FORCE_PROXY:-}"
DNS_ONLY="${MB_DNS_ONLY:-0}"
DNS_BLOCK="${MB_DNS_BLOCK:-0}"
[ "$DNS_BLOCK" != 1 ] || [ "$DNS_ONLY" = 1 ] || exit 1
if [ "$DNS_ONLY" = 1 ]; then
	[ "$DNS_PORT" = 5301 ] || exit 1
	case "$LAN" in *[!A-Za-z0-9_.-]*) exit 1 ;; esac
	[ "${#LAN}" -le 15 ] || exit 1
	BYPASS=0
fi
DNS_INPUT=""
if [ "$DNS_PORT" = 5301 ]; then
	DNS_INPUT="
	chain dns_input {
		type filter hook input priority filter; policy accept;
		iifname \"$LAN\" meta l4proto { tcp, udp } th dport $DNS_PORT ct status dnat ct original proto-dst 53 return
		meta l4proto { tcp, udp } th dport $DNS_PORT drop
	}"
fi

V4_LOCAL="{ 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 224.0.0.0/4, 240.0.0.0/4 }"
V6_LOCAL="{ ::1, fc00::/7, fe80::/10 }"

# direct-bypass (MB_DIRECT_BYPASS=1): RU-CIDR минует Xray, маршрутизируется ядром нативно.
# Сеты mb_ru4/mb_ru6 объявляются в таблице, элементы подгружаются из ru4.nft/ru6.nft после создания.
# prerouting: @mb_ru4/6 -> return (не в tproxy). forward: @mb_ru4/6 -> accept (kill-switch не дропает RU).
# Domains and geo lists require Xray's matcher. Their resolved addresses cannot
# safely use a kernel geo shortcut. IP-only lists retain the force-set fast path.
MATCH_PROTOCOL=""
if printf '%s\n' "$FORCE" | sed '/^[[:space:]]*#/d' | tr ',' '\n' | tr -d ' \t\r' | grep -Ev '^#|^$' |
	grep -Ev '^[0-9]+(\.[0-9]+){3}(/[0-9]+)?$|^[0-9a-fA-F:]*:[0-9a-fA-F:]*(/[0-9]+)?$|^::[fF]{4}:[0-9]+(\.[0-9]+){3}(/[0-9]+)?$' | grep -q .; then
	MATCH_PROTOCOL='meta l4proto != { tcp, udp } '
fi

BYPASS_SETS=""
BYPASS_PRE=""
BYPASS_FWD=""
if [ "$BYPASS" = 1 ]; then
	BYPASS_SETS="
	set mb_ru4 { type ipv4_addr; flags interval; auto-merge; }
	set mb_ru6 { type ipv6_addr; flags interval; auto-merge; }"
	BYPASS_PRE="
		iifname \"$LAN\" ${MATCH_PROTOCOL}ip daddr @mb_ru4 return
		iifname \"$LAN\" ${MATCH_PROTOCOL}ip6 daddr @mb_ru6 return"
	BYPASS_FWD="
		iifname \"$LAN\" ${MATCH_PROTOCOL}ip daddr @mb_ru4 accept
		iifname \"$LAN\" ${MATCH_PROTOCOL}ip6 daddr @mb_ru6 accept"
fi

# force-proxy (MB_FORCE_PROXY): сырой пользовательский список «через туннель» (UCI custom_proxy).
# Явный выбор пользователя обязан быть сильнее ядерного geo-обхода: RU-адрес в списке иначе
# возвращается правилом @mb_ru4 return, до Xray не доходит вовсе, и правило в xray.json оказывается
# мёртвым — снаружи это «список не применился». Отсюда два инварианта: tproxy для этих адресов стоит
# ВЫШЕ bypass-return, а forward — дропает их РАНЬШЕ bypass-accept, иначе при упавшем Xray tproxy не
# находит сокет, пакет доезжает до forward и уходит наружу через @mb_ru4 accept: fail-open ровно для
# адреса, помеченного «только через туннель» (для не-RU адреса там сработал бы drop).
#
# Разбор и валидация — ЗДЕСЬ, а не у вызывающего: apply.sh единственный потребитель списка и
# единственное место, где известно, что примет nft; вторая копия правил разъехалась бы с этой.
# Разделители те же, что у classifyList() в src/generator/routing.uc (иначе firewall и xray.json
# разошлись бы на одной и той же строке): запятая и перевод строки, запись тримится, `#` —
# комментарий. Домены, geosite:/geoip: и битый ввод отсеиваются: nft-сет принимает только адреса,
# остальное разбирает Xray. Проверка строгая (октеты 0-255, префикс 0-32/0-128) — `999.999.999.999`
# и `1.2.3.4/33` проходят «похоже на адрес», но отклоняются уже ядром.
# `tproxy ip/ip6 to` — семейство обязано быть явным: в inet-таблице рядом с `ip daddr` голое
# `tproxy to` даёт «conflicting protocols specified: ip vs. unknown», и документ не применяется
# ЦЕЛИКОМ (проверено на железе) — т.е. молча остаётся прежний firewall без force-правил.
FORCE_OCT='(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])'
FORCE_RE="^$FORCE_OCT(\.$FORCE_OCT){3}(/(3[0-2]|[12]?[0-9]))?\$|^[0-9A-Fa-f:]*:[0-9A-Fa-f:]*(/(12[0-8]|1[01][0-9]|[1-9]?[0-9]))?\$"

unmap_v4() {
	awk -F/ 'tolower($1) !~ /^::ffff:[0-9.]+$/ { print; next } NF == 1 { print substr($1, 8); next } NF == 2 && $2 ~ /^[0-9]+$/ && $2 <= 32 { print substr($1, 8) "/" $2 }'
}

F4=""
F6=""
while IFS= read -r entry; do
	case "$entry" in
		*:*) F6="$F6${F6:+ }$entry" ;;
		*) F4="$F4${F4:+ }$entry" ;;
	esac
done <<EOF
$(echo "$FORCE" | tr ',' '\n' | tr -d ' \t\r' | unmap_v4 | grep -E "$FORCE_RE")
EOF

FORCE_SETS=""
FORCE_PRE=""
FORCE_FWD=""
if [ "$BYPASS" = 1 ]; then
	if [ -n "$F4" ]; then
		FORCE_SETS="$FORCE_SETS
	set mb_force4 { type ipv4_addr; flags interval; auto-merge; }"
		FORCE_PRE="$FORCE_PRE
		iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @mb_force4 $COUNTER tproxy ip to :$PORT meta mark set $MARK"
		FORCE_FWD="$FORCE_FWD
		iifname \"$LAN\" ip daddr @mb_force4 $COUNTER drop"
	fi
	if [ -n "$F6" ]; then
		FORCE_SETS="$FORCE_SETS
	set mb_force6 { type ipv6_addr; flags interval; auto-merge; }"
		FORCE_PRE="$FORCE_PRE
		iifname \"$LAN\" meta l4proto { tcp, udp } ip6 daddr @mb_force6 $COUNTER tproxy ip6 to :$PORT meta mark set $MARK"
		FORCE_FWD="$FORCE_FWD
		iifname \"$LAN\" ip6 daddr @mb_force6 $COUNTER drop"
	fi
fi

# Corporate sets are always present so the observer can change only their elements
# in one nft transaction. Boot/reload defaults to direct until health is confirmed.
CORP_SETS="
 set corp_exact_direct { type ipv4_addr . inet_service; flags timeout; }
 set corp_exact_proxy { type ipv4_addr . inet_service; flags timeout; }
 set corp_wild_direct { type ipv4_addr; flags timeout; }
 set corp_wild_proxy { type ipv4_addr; flags timeout; }"
# Recalculate element lifetimes on every firewall rebuild. A reload must not
# start the TTL/grace clock of an already installed domain a second time.
CORP_FILE="${MB_CORPORATE_SETS:-/tmp/mb-runtime/corporate-sets.json}"
if [ -e "$CORP_FILE" ] || [ -L "$CORP_FILE" ]; then
	CORP_LIB="${MB_CORPORATE_LIB:-/usr/share/rpcd/ucode/lib/monkey-business}"
	CORP_SETS="$(ucode -L "$CORP_LIB/generator/*.uc" -L "$CORP_LIB/runtime/*.uc" -e '
		import { lstat, dirname, readfile } from "fs";
		import { privateJson } from "private-store";
		import { declarations } from "corporate-nft";
		let path = ARGV[0], parent = lstat(dirname(path)), file = lstat(path);
		if (parent == null || parent.type != "directory" || parent.uid != 0 || (parent.mode & 0o777) != 0o700 ||
			file == null || (file.mode & 0o777) != 0o600) exit(1);
		let state = privateJson(path, 1048576);
		if (state == null) exit(1);
		let now = +split(readfile("/proc/uptime"), " ")[0];
		print(declarations(state.rules, state.policies, state.dns, now));
	' "$CORP_FILE")" || { echo 'unsafe corporate policy file' >&2; exit 1; }
fi
CORP_PRE="
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_direct return
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_proxy $COUNTER tproxy ip to 127.0.0.1:$CORP_PORT meta mark set $MARK accept
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_direct return
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_proxy $COUNTER tproxy ip to 127.0.0.1:$CORP_PORT meta mark set $MARK accept"
CORP_FWD="
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_direct accept
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_proxy drop
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_direct accept
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_proxy drop"
CORP_DNS="
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_direct return
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr . th dport @corp_exact_proxy return
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_direct return
 iifname \"$LAN\" meta l4proto { tcp, udp } ip daddr @corp_wild_proxy return"

# Kill-switch leak-guard собирается в forward-цепочку только при MB_KILL_SWITCH=1.
FORWARD="
 chain forward {
 type filter hook forward priority filter; policy accept;$CORP_FWD
 }"
if [ "$KILL" = 1 ]; then
	FORWARD="
	chain forward {
		type filter hook forward priority filter; policy accept;$CORP_FWD
		iifname \"$LAN\" ip daddr $V4_LOCAL accept
		iifname \"$LAN\" ip6 daddr $V6_LOCAL accept$FORCE_FWD$BYPASS_FWD
		iifname \"$LAN\" $COUNTER drop
	}"
fi

PREROUTING="
	chain prerouting {
		type filter hook prerouting priority mangle; policy accept;$CORP_PRE
		ip daddr $V4_LOCAL return
		ip6 daddr $V6_LOCAL return
		iifname \"$LAN\" meta l4proto { tcp, udp } th dport 53 return$FORCE_PRE$BYPASS_PRE
		iifname \"$LAN\" meta l4proto { tcp, udp } $COUNTER tproxy to :$PORT meta mark set $MARK
	}"
if [ "$DNS_ONLY" = 1 ]; then
	PREROUTING=""
	FORWARD=""
fi

DNS_REDIRECT="iifname \"$LAN\" meta l4proto { tcp, udp } th dport 53 $COUNTER redirect to :$DNS_PORT"
DNS_STARTUP=""
if [ "$DNS_BLOCK" = 1 ]; then
	DNS_REDIRECT=""
	DNS_STARTUP="
	chain dns_startup {
		type filter hook prerouting priority -106; policy accept;$CORP_DNS
		iifname \"$LAN\" meta l4proto { tcp, udp } th dport 53 $COUNTER drop
	}"
fi
# nft changes the rule, not the existing NAT decision of a reused DNS socket.
previous_dns="$(nft list chain inet monkey_business dns_dnat 2>/dev/null |
	awk '$1 == "iifname" && $(NF-2) == "redirect" && $(NF-1) == "to" && $NF ~ /^:530[01]$/ {
		gsub(/"/, "", $2); print $2, substr($NF, 2); exit
	}')"
old_port=''
if [ -n "$previous_dns" ] && { [ "${previous_dns#* }" != "$DNS_PORT" ] || [ "$DNS_BLOCK" = 1 ]; }; then
	command -v conntrack >/dev/null || exit 1
	old_lan="${previous_dns% *}"
	old_port="${previous_dns#* }"
fi

# Сначала nft (set -e прервёт при сбое ДО policy-routing -> нет окна утечки с ip-rule без nft).
# Своп таблицы ОДНОЙ транзакцией: отдельный `nft delete table` перед созданием открывал окно, в
# котором нет ни kill-switch, ни tproxy — форвард LAN->WAN уходил открытым через fw4 (на каждом
# reload, т.е. и на каждом тике watchdog'а). Идиома: add (idempotent, delete требует существования)
# -> delete -> create; nft применяет файл целиком либо не применяет вовсе.
# `th dport 53 return` стоит выше bypass/force-правил намеренно: обе прежние ветки для :53 всё равно
# заканчивались return, так что порядок между ними ничего не менял, — зато теперь force не может
# утащить DNS в tproxy. Клиентский :53 обязан идти в dns_dnat -> Xray dns-инбаунд (raw-UDP-53 через
# прокси не ходит), и это верно независимо от того, что пользователь вписал в список.
nft -f - <<EOF || exit 1
table inet monkey_business
delete table inet monkey_business
table inet monkey_business {$BYPASS_SETS$FORCE_SETS$CORP_SETS$PREROUTING
	chain dns_dnat {
		type nat hook prerouting priority -105; policy accept;$CORP_DNS
		$DNS_REDIRECT
	}$DNS_INPUT$DNS_STARTUP$FORWARD
}
EOF
if [ -n "${old_port:-}" ]; then
	for family in 4 6; do
		addrs="$(ip "-$family" addr show dev "$old_lan")" || exit 1
		for addr in $(printf '%s\n' "$addrs" | awk '$1 == "inet" || $1 == "inet6" { split($2, a, "/"); print a[1] }'); do
			for proto in udp tcp; do
				if ! result="$(LC_ALL=C conntrack -D -f "ipv$family" -p "$proto" --dport 53 \
					--reply-port-src "$old_port" --reply-src "$addr" --dst-nat 2>&1)"; then
					case "$result" in *': 0 flow entries have been deleted.') ;; *) printf '%s\n' "$result" >&2; exit 1 ;; esac
				fi
			done
		done
	done
fi
if [ "$DNS_ONLY" = 1 ]; then
	MB_KEEP_DNS=1 sh "${0%/*}/flush.sh"
	exit $?
fi

# Элементы force-сетов — отдельной транзакцией, по той же причине, что и RU-сеты ниже: запись, которую
# не примет nft, не должна ронять документ с kill-switch. Загружаем ПООДИНОЧКЕ и ДО RU-сетов.
# Поодиночке — потому что одна транзакция на весь список означала бы «одна опечатка пользователя
# отменяет фикс для всех соседних адресов», причём молча; теперь битая запись теряет только себя и
# попадает в лог. До RU-сетов — потому что между двумя загрузками есть окно, где mb_ru4 уже полон, а
# mb_force4 ещё пуст: пакет к форсированному RU-адресу в этот момент ушёл бы напрямую, а
# установившееся в окне TCP-соединение осталось бы direct на весь свой срок.
FORCE_OK=""
if [ "$BYPASS" = 1 ]; then
	for e in $F4 $F6; do
		case "$e" in
			*:*) s=mb_force6 ;;
			*) s=mb_force4 ;;
		esac
		if err="$(nft add element inet monkey_business "$s" "{ $e }" 2>&1)"; then
			FORCE_OK="$FORCE_OK${FORCE_OK:+ }$e"
		else
			echo "force-proxy: nft rejected $e: $err"
		fi
	done
fi

# direct-bypass: подгрузить элементы RU-сетов в уже созданную таблицу (guarded, не фатально).
# Намеренно ОТДЕЛЬНЫМИ транзакциями, а не внутри документа выше: битый/обрезанный ru4.nft уронил бы
# весь документ, а на загрузке (прежней таблицы нет) это firewall без kill-switch. Худший случай
# здесь — пустой bypass: RU-трафик идёт через туннель, но правила на месте.
if [ "$BYPASS" = 1 ]; then
	[ -f "$RUSET_DIR/ru4.nft" ] && nft -f "$RUSET_DIR/ru4.nft" 2>/dev/null || true
	[ -f "$RUSET_DIR/ru6.nft" ] && nft -f "$RUSET_DIR/ru6.nft" 2>/dev/null || true
fi

# `ip rule add` дубликаты не проверяет, а apply.sh зовётся на каждом старте и каждом config_apply
# (watchdog делает это по нескольку раз за инцидент) — правила копились бы до flush.sh, который
# снимает ровно одно. Снимаем все свои и ставим одно: результат не зависит от числа прошлых вызовов.
# Потолок обязателен: цикл «пока удаляется» на стабе/реализации `ip`, всегда возвращающей 0,
# крутился бы вечно, а восемь снятий с запасом покрывают любое реальное накопление.
i=0
while [ "$i" -lt 8 ] && ip rule del fwmark "$MARK" lookup "$TABLE" 2>/dev/null; do i=$((i + 1)); done
ip rule add fwmark "$MARK" lookup "$TABLE" 2>/dev/null || exit 1
ip route replace local 0.0.0.0/0 dev lo table "$TABLE" 2>/dev/null || exit 1

# force=[…] перечисляет РЕАЛЬНО принятые ядром адреса, а не разобранные из списка: при bypass=0
# force-сетов нет вовсе, а отклонённая запись выше уже отдельной строкой в логе. Иначе строка
# рапортовала бы «применено» в обоих отказных сценариях — а лог здесь первое, куда смотрят, потому
# что снаружи баг выглядит как «список не применился».
echo "tproxy firewall applied (port=$PORT mark=$MARK lan=$LAN kill_switch=$KILL bypass=$BYPASS force=[$FORCE_OK] dns=>:$DNS_PORT)"
