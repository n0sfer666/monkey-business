#!/bin/sh
# Загрузка rpcd-плагина в БОЕВОЙ раскладке. Это единственный файл проекта с АБСОЛЮТНЫМИ импортами
# (/usr/share/rpcd/ucode/lib/monkey-business/...), и до этого теста его не компилировало ничто:
# опечатка в пути или в имени экспорта всплыла бы только на устройстве, где rpcd просто не
# зарегистрирует ubus-объект — а это разом мёртвый дашборд И мёртвый failover (watchdog ходит
# через `ubus call monkey-business config_apply`).
#
# Раскладываем src/ туда, куда его кладёт packaging, подсовываем стаб uci (нативного модуля в
# тест-образе нет) и выполняем плагин. Сверяем таблицу методов: она же — контракт ACL.
set -u

SELF_DIR=$(dirname "$0")
ROOT="$SELF_DIR/../.."
LIB=/usr/share/rpcd/ucode/lib/monkey-business
EXPECT="availability_cancel,availability_settings_apply,availability_settings_get,availability_start,availability_status,check_exit,config_apply,dns_validate,geo_install,geo_status,geo_update,hysteria_install,hysteria_status,owner_capture_cancel,owner_capture_poll,owner_capture_start,parse_uri,routing_apply,routing_check,routing_get,routing_validate,server_connect,server_link,server_ping,servers_list,servers_order_apply,servers_order_get,servers_ping,service_toggle,set_mode,set_routing,status,subscription_add,subscription_autoswitch,subscription_hwid,subscription_identity,subscription_identity_set,subscription_owner_ack,subscription_owner_delete,subscription_owner_missing,subscription_owner_save,subscription_ping,subscription_select,subscription_update"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

PASS=0; FAIL=0
eq() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL $1: want[$3] got[$2]"; fi; }

# Вне контейнера в /usr/share писать нечем и незачем — тест пропускается, а не падает.
if ! mkdir -p "$LIB" 2>/dev/null; then
	echo "plugin_load_test: SKIP (нет доступа к $LIB, запускай через make test-unit)"
	exit 0
fi
cp -R "$ROOT/src/." "$LIB/"

cat > "$T/uci.uc" <<'EOF'
function cursor() {
	return {
		foreach: function() {}, get: function() {}, set: function() {},
		add: function() { return "cfg"; }, delete: function() {},
		commit: function() { return true; },
	};
}
export { cursor };
EOF

cat > "$T/run.uc" <<EOF
let plugin = loadfile("$ROOT/root/usr/share/rpcd/ucode/monkey-business.uc");
let obj = plugin();
print(join(",", sort(keys(obj["monkey-business"]))));
EOF

got=$(ucode -L "$T/*.uc" "$T/run.uc" 2>"$T/err")
if [ -s "$T/err" ]; then
	FAIL=$((FAIL+1))
	echo "FAIL plugin.load:"
	cat "$T/err"
fi
eq "plugin.methods" "$got" "$EXPECT"

# buildCtx собирается на каждый вызов метода: несуществующий импорт или опечатка в имени
# рантайм-функции падает именно тут, а не на этапе загрузки.
cat > "$T/call.uc" <<EOF
let plugin = loadfile("$ROOT/root/usr/share/rpcd/ucode/monkey-business.uc");
let m = plugin()["monkey-business"];
let r = m.servers_list.call({ args: {} });
print(type(r.servers), " ", sprintf("%J", m.config_apply.args));
EOF
got=$(ucode -L "$T/*.uc" "$T/call.uc" 2>"$T/err2")
if [ -s "$T/err2" ]; then
	FAIL=$((FAIL+1))
	echo "FAIL plugin.dispatch:"
	cat "$T/err2"
fi
eq "plugin.dispatch" "$got" 'array { "deadline": 0, "keep": false }'

echo "plugin_load_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
