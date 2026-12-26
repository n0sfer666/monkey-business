#!/bin/sh
# Invoked over SSH by deploy-vm.sh, with an archive built on the trusted client.
# OpenWrt uses BusyBox ash, which supports function-local variables.
# shellcheck disable=SC3043
set -eu
umask 077
export LC_ALL=C
stage=$1
opt_in=$2
case "$opt_in" in ''|1) ;; *) exit 2;; esac
unpack_kib=$3
case "$unpack_kib" in ''|*[!0-9]*) exit 2;; esac
runtime=/tmp/mb-runtime
config=/etc/config/monkey-business
plugin=/usr/share/rpcd/ucode/monkey-business.uc
observer=monkey-business-observer
journal=/etc/init.d/mb-incident-log

fail() { printf 'Update: %s\n' "$*" >&2; exit 1; }
file_meta() {
	ucode -e '
		import { lstat } from "fs";
		let stat = lstat(ARGV[1]);
		if (stat == null) exit(1);
		switch (ARGV[0]) {
		case "owner-mode": printf("%d:%o", stat.uid, stat.mode & 0o7777); break;
		case "owner-group": printf("%d:%d", stat.uid, stat.gid); break;
		case "owner": print(stat.uid); break;
		case "mode": printf("%o", stat.mode & 0o7777); break;
		case "mtime": print(stat.mtime); break;
		case "size": print(stat.size); break;
		default: exit(1);
		}
	' "$1" "$2"
}

refresh_luci_cache() {
	local stamp="$1" old newest next
	[ ! -L "$stamp" ] || return 1
	old=$(file_meta mtime "$stamp") || return 1
	# Also repair an earlier update that installed the UI without bumping its URL.
	newest=$(ucode -e '
		import { lstat, readfile } from "fs";
		let paths = readfile(ARGV[0]), newest = 0;
		if (paths == null) exit(1);
		for (let path in split(paths, "\n")) {
			if (index(path, "www/luci-static/resources/view/monkey-business/") != 0) continue;
			let file = lstat(ARGV[1] + "/" + path);
			if (file == null) exit(1);
			newest = max(newest, file.mtime);
		}
		print(newest);
	' "$2" "$3") || return 1
	if [ "$newest" -le "$old" ] &&
	   ! grep -qE '^(www/luci-static/resources/view/monkey-business/|usr/lib/lua/luci/i18n/monkey-business\.ru\.lmo$)' "$4"; then
		return 0
	fi
	next=$(date +%s) || return 1
	if [ "$newest" -gt "$next" ]; then next=$newest; fi
	# Two updates in the same second still need different LuCI resource URLs.
	if [ "$old" -ge "$next" ]; then next=$((old + 1)); fi
	touch -m -c -d "@$next" "$stamp" && [ "$(file_meta mtime "$stamp")" = "$next" ] || return 1
	printf '>> LuCI cache version: %s -> %s\n' "$old" "$next"
}
case "$stage" in /tmp/mb-deploy.??????????) ;; *) fail 'invalid staging directory';; esac
case "${stage#/tmp/mb-deploy.}" in *[!a-zA-Z0-9]*) fail 'invalid staging suffix';; esac
[ ! -L "$stage" ] && [ "$(file_meta owner-mode "$stage")" = 0:700 ] || fail 'unsafe staging directory'

candidate=$stage/candidate
backup=$stage/backup
settings=$stage/settings
uci_session=''
manifest=$stage/manifest
changed=$stage/changed
created=$stage/created
rollback_failed=0
pending=''
rpcd_touched=0
observer_touched=0
recovery_touched=0
journal_touched=0
uci_touched=0

service_pid() {
	ubus -t 3 call service list "{\"name\":\"$1\"}" |
		jsonfilter -e "@[\"$1\"].instances.$2.pid"
}

wait_new_pid() {
	local pid previous='' attempts=0
	while [ "$attempts" -lt 12 ]; do
		pid=$(service_pid "$1" "$2") || pid=''
		case "$pid" in
			''|*[!0-9]*) ;;
			*) if [ "$pid" != "$3" ] && [ "$pid" = "$previous" ] && kill -0 "$pid" 2>/dev/null; then return 0; fi ;;
		esac
		previous=$pid
		attempts=$((attempts + 1))
		sleep 1
	done
	return 1
}

restart_rpcd() {
	local old
	old=$(service_pid rpcd instance1) || old=''
	timeout 8 /etc/init.d/rpcd restart >/dev/null && wait_new_pid rpcd instance1 "$old"
}

restart_observer_instance() {
	local old
	old=$(service_pid "$observer" "$1") || return 1
	[ -n "$old" ] || return 1
	ubus -t 4 call service signal "{\"name\":\"$observer\",\"instance\":\"$1\",\"signal\":15}" >/dev/null &&
		wait_new_pid "$observer" "$1" "$old"
}

rpc_ok() {
	local running
	running=$(ubus -t 4 call monkey-business status | jsonfilter -e '@.running') || return 1
	[ "$running" = "$vpn_running" ]
}

wait_rpc() {
	local attempts=0
	until rpc_ok; do
		attempts=$((attempts + 1))
		[ "$attempts" -lt 6 ] || return 1
		sleep 1
	done
}

stop_journal() {
	local state attempts=0
	state=$(ubus -t 3 call service list '{"name":"mb-incident-log"}') || return 1
	if [ -z "$(printf '%s' "$state" | jsonfilter -e '@["mb-incident-log"].instances.instance1')" ]; then return 0; fi
	timeout 8 "$journal" stop >/dev/null 2>&1 || return 1
	# procd acknowledges the stop before the instance has finished SIGTERM cleanup.
	while [ "$attempts" -lt 8 ]; do
		state=$(ubus -t 3 call service list '{"name":"mb-incident-log"}') || return 1
		if [ -z "$(printf '%s' "$state" | jsonfilter -e '@["mb-incident-log"].instances.instance1')" ]; then return 0; fi
		attempts=$((attempts + 1))
		sleep 1
	done
	return 1
}

file_replace() {
	local source="$1" dest="$2" mode="$3" owner="${4:-0:0}"
	pending=$(mktemp "${dest%/*}/.mb-update.XXXXXXXXXX") || return 1
	if ! { cat "$source" >"$pending" && chown "$owner" "$pending" &&
		chmod "$mode" "$pending" && mv -f "$pending" "$dest"; }; then
		rm -f "$pending"
		pending=''
		return 1
	fi
	pending=''
}

uci_clean() {
	local changes
	changes=$(uci changes monkey-business) && [ -z "$changes" ]
}

diagnostics_value() {
	local values
	# libuci's absolute-path mode ignores all staged deltas and overrides.
	values=$(uci show "$config") || return 1
	printf '%s\n' "$values" | awk -F= '
		$1 == "monkey-business.diagnostics" { section = $2 }
		$1 == "monkey-business.diagnostics.enabled" { enabled = $2 }
		END {
			if (section == "") print "absent";
			else if (section != "diagnostics") exit 1;
			else if (enabled == "") print "unset";
			else if (enabled == "\0470\047") print "0";
			else if (enabled == "\0471\047") print "1";
			else exit 1;
		}'
}

close_uci_session() {
	[ -n "$uci_session" ] || return 0
	ubus -t 4 call session destroy "{\"ubus_rpc_session\":\"$uci_session\"}" >/dev/null || return 1
	uci_session=''
}

open_uci_session() {
	local sid
	close_uci_session || return 1
	sid=$(ubus -t 4 call session create '{"timeout":30}' | jsonfilter -e '@.ubus_rpc_session') || return 1
	case "$sid" in *[!a-f0-9]*) return 1;; esac
	[ "${#sid}" = 32 ] || return 1
	uci_session=$sid
	ubus -t 4 call session grant "{\"ubus_rpc_session\":\"$sid\",\"scope\":\"uci\",\"objects\":[[\"monkey-business\",\"read\"],[\"monkey-business\",\"write\"]]}" >/dev/null
}

diagnostics_uci() {
	ubus -t 4 call uci "$1" "{\"config\":\"monkey-business\",\"ubus_rpc_session\":\"$uci_session\"${2:-}}" >/dev/null
}

apply_diagnostics() {
	local current
	uci_clean && current=$(diagnostics_value) && [ "$current" = "$old_diagnostics" ] &&
		open_uci_session || return 1
	if [ "$current" = absent ]; then
		diagnostics_uci add ',"type":"diagnostics","name":"diagnostics","values":{"enabled":"1"}' || return 1
	else
		diagnostics_uci set ',"section":"diagnostics","values":{"enabled":"1"}' || return 1
	fi
	diagnostics_uci commit && close_uci_session && current=$(diagnostics_value) && [ "$current" = 1 ]
}

restore_diagnostics() {
	local current restored="$old_diagnostics"
	uci_clean && current=$(diagnostics_value) || return 1
	[ "$current" = "$old_diagnostics" ] && return 0
	[ "$current" = 1 ] && open_uci_session || return 1
	case "$old_diagnostics" in
		absent|unset)
			# Do not remove a section another administrator may have used.
			diagnostics_uci delete ',"section":"diagnostics","option":"enabled"' || return 1
			restored='unset';;
		0) diagnostics_uci set ',"section":"diagnostics","values":{"enabled":"0"}' || return 1;;
		*) return 1;;
	esac
	diagnostics_uci commit && close_uci_session &&
		current=$(diagnostics_value) && [ "$current" = "$restored" ]
}

rollback_problem() {
	printf 'Rollback: %s\n' "$*" >&2
	rollback_failed=1
}

cleanup() {
	local rc=$? path old dir
	trap '' HUP INT TERM
	set +e
	[ -z "$pending" ] || rm -f "$pending"
	if [ "$rc" -ne 0 ] && { [ -s "$changed" ] || [ "$uci_touched" = 1 ] || [ "$journal_touched" = 1 ]; }; then
		echo '>> restoring previous project files and touched processes' >&2
		if [ "$journal_touched" = 1 ]; then
			stop_journal || rollback_problem 'cannot stop new journal instance'
			if [ "$journal_enabled" = 0 ]; then "$journal" disable || rollback_problem 'cannot restore journal boot registration'; fi
		fi
		# Destroying the session waits behind any synchronous rpcd commit already
		# in flight, including one whose local ubus client was interrupted.
		if close_uci_session; then
			if [ "$uci_touched" = 1 ]; then restore_diagnostics || rollback_problem 'could not restore diagnostics setting'; fi
			close_uci_session || rollback_problem 'could not close rollback UCI session'
		else
			rollback_problem 'could not close update UCI session'
		fi
		while IFS= read -r path; do
			old=$backup/$path
			if [ -f "$old" ]; then
				file_replace "$old" "/$path" "$(file_meta mode "$old")" "$(file_meta owner-group "$old")" ||
					rollback_problem "could not restore $path"
			else
				rm -f "/$path" || rollback_problem "could not remove new $path"
			fi
		done < "$changed"
		[ -z "$pending" ] || rm -f "$pending"
		if [ "$rpcd_touched" = 1 ] && ! { restart_rpcd && wait_rpc; }; then rollback_problem 'rpcd did not recover'; fi
		if [ "$observer_touched" = 1 ]; then restart_observer_instance observer || rollback_problem 'observer did not recover'; fi
		if [ "$recovery_touched" = 1 ]; then restart_observer_instance recovery || rollback_problem 'recovery did not respawn'; fi
		if [ "$journal_touched" = 1 ] && [ -x "$journal" ]; then
			if [ "$journal_enabled" = 1 ]; then "$journal" enable || rollback_problem 'journal boot link did not recover'; fi
			if [ "$journal_running" = 1 ]; then
				if ! { timeout 8 "$journal" start && wait_new_pid mb-incident-log instance1 ''; }; then
					rollback_problem 'journal did not recover'
				fi
			fi
		fi
	fi
	if [ "$rc" -ne 0 ] && [ -s "$created" ]; then
		if awk '{dirs[NR]=$0} END {for (i=NR; i>0; i--) print dirs[i]}' "$created" > "$stage/reverse-dirs"; then
			while IFS= read -r dir; do
				if [ -d "$dir" ]; then rmdir "$dir" || rollback_problem "could not remove $dir"; fi
			done < "$stage/reverse-dirs"
		else
			rollback_problem 'could not read new-directory journal'
		fi
	fi
	if [ "$rollback_failed" = 1 ]; then
		printf 'Automatic rollback incomplete; preserved %s\n' "$stage" >&2
	else
		rm -rf "$stage"
	fi
	return "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

owned_file() {
	case "$1" in
		''|*[!a-zA-Z0-9._/-]*|/*|*//*|*/../*|*/./*|*/..|*/.) return 1;;
	esac
	case "$1" in
		etc/init.d/monkey-business|etc/init.d/monkey-business-observer|etc/init.d/monkey-business-dns|etc/init.d/mb-boothealth|etc/init.d/mb-incident-log|\
		etc/hotplug.d/iface/95-mb-incident-log|usr/share/rpcd/ucode/monkey-business.uc|\
		usr/share/rpcd/ucode/lib/monkey-business/*|usr/share/monkey-business/*|\
		usr/lib/lua/luci/i18n/monkey-business.ru.lmo|usr/share/luci/menu.d/luci-app-monkey-business.json|\
		usr/share/rpcd/acl.d/luci-app-monkey-business.json|www/luci-static/resources/view/monkey-business/*) return 0;;
	esac
	return 1
}

check_parents() {
	local dir="${1%/*}"
	while [ -n "$dir" ]; do
		[ ! -L "$dir" ] || return 1
		if [ -e "$dir" ]; then
			[ -d "$dir" ] && [ "$(file_meta owner "$dir")" = 0 ] || return 1
		fi
		dir=${dir%/*}
	done
}

ensure_parent() {
	local dir="${1%/*}"
	[ ! -L "$dir" ] || return 1
	[ -d "$dir" ] && return 0
	ensure_parent "$dir" && printf '%s\n' "$dir" >> "$created" && mkdir -m 755 "$dir"
}

snapshot() {
	local path pid service statline instance
	cat /proc/sys/kernel/random/boot_id
	service=$(ubus -t 3 call service list '{"name":"monkey-business"}') || return 1
	for instance in instance1 hysteria; do
		pid=$(printf '%s' "$service" | jsonfilter -e "@[\"monkey-business\"].instances.$instance.pid") || pid=''
		case "$pid" in
			'') if [ "$vpn_running:$instance" = true:instance1 ]; then return 1; fi; continue;;
			*[!0-9]*) return 1;;
		esac
		statline=$(cat "/proc/$pid/stat") || return 1
		printf '%s %s\n' "$instance" "$pid"
		printf '%s\n' "${statline##*) }" | awk '{print $20}'
	done
	service=$(ubus -t 3 call service list '{"name":"monkey-business-dns"}') || return 1
	pid=$(printf '%s' "$service" | jsonfilter -e '@["monkey-business-dns"].instances.resolver.pid') || pid=''
	case "$pid" in
		'');;
		*[!0-9]*) return 1;;
		*)
			statline=$(cat "/proc/$pid/stat") || return 1
			printf 'resolver %s\n' "$pid"
			printf '%s\n' "${statline##*) }" | awk '{print $20}';;
	esac
	for path in /etc/monkey-business/active /etc/monkey-business/xray.json /etc/monkey-business/hysteria.json /etc/monkey-business/xray-dns.json; do
		if [ -f "$path" ]; then sha256sum "$path" || return 1; fi
	done
}

if ! { [ "$(uname -m)" = aarch64 ] && [ -r /etc/openwrt_release ] && [ -f "$config" ] && [ ! -L "$config" ] &&
	[ -f "$plugin" ] && [ ! -L "$plugin" ] && check_parents "$config"; }; then
	fail 'requires an installed ARM64 OpenWrt gateway with regular configuration paths'
fi
for cmd in ucode ubus uci nft timeout curl flock conntrack xray jsonfilter; do
	command -v "$cmd" >/dev/null || fail "missing runtime command: $cmd"
done
if command -v apk >/dev/null; then
	for pkg in ucode-mod-uci ucode-mod-fs rpcd-mod-ucode ucode-mod-socket kmod-nft-tproxy kmod-nft-socket; do
		apk info -e "$pkg" >/dev/null 2>&1 || fail "missing runtime package: $pkg"
	done
fi
[ ! -L "$runtime" ] && [ "$(file_meta owner-mode "$runtime")" = 0:700 ] &&
	[ -f "$runtime/mutation.lock" ] && [ ! -L "$runtime/mutation.lock" ] &&
	[ "$(file_meta owner-mode "$runtime/mutation.lock")" = 0:600 ] || fail 'unsafe or missing project mutation lock'
exec 9< "$runtime/mutation.lock"
flock -xn 9 || fail 'configuration mutation or update already in progress'
[ ! -e "$runtime/corporate-transition.json" ] || fail 'corporate transition pending'
uci_clean || fail 'uncommitted or unreadable UCI changes'
for instance in observer recovery; do
	[ -n "$(service_pid "$observer" "$instance")" ] || fail "procd instance $instance unavailable"
done
vpn_running=$(ubus -t 4 call monkey-business status | jsonfilter -e '@.running')
case "$vpn_running" in true|false) ;; *) fail 'cannot read running state';; esac
if [ "$vpn_running" = true ]; then
	[ "$(jsonfilter -i "$runtime/recovery.json" -e '@.phase' -e '@.active')" = "$(printf 'healthy\nfalse')" ] ||
		fail 'VPN recovery is not idle and healthy'
fi

ram=$(df -Pk "$stage" | awk 'END {print $4}')
[ "$ram" -ge "$((unpack_kib + 4096))" ] || fail 'not enough staging space to extract update'
mkdir "$candidate" "$backup"
tar -xzf "$stage/archive.tgz" -C "$candidate"
find "$candidate" ! -type d -print > "$stage/paths"
: > "$manifest"
backup_kib=0
while IFS= read -r source; do
	path=${source#"$candidate/"}
	if ! { owned_file "$path" && [ -f "$source" ] && [ ! -L "$source" ] && check_parents "/$path"; }; then
		fail "unsafe package path: $path"
	fi
	if [ -e "/$path" ] || [ -L "/$path" ]; then
		[ -f "/$path" ] && [ ! -L "/$path" ] || fail "unsafe target file: $path"
		owner=$(file_meta owner "/$path")
		if [ "$owner" != 0 ]; then
			# The legacy SSH installer missed this one init script when normalizing
			# archive ownership. Migrate only this known, protected path.
			if ! { [ "$path" = etc/init.d/monkey-business-observer ] &&
				[ "$(file_meta mode "/$path")" = 755 ] &&
				! awk -F: -v uid="$owner" '$3 == uid { found = 1 } END { exit !found }' /etc/passwd; }; then
				fail "unsafe target owner: $path"
			fi
		fi
		original_size=$(file_meta size "/$path")
		backup_kib=$((backup_kib + (original_size + 1023) / 1024 + 4))
	fi
	printf '%s\n' "$path" >> "$manifest"
done < "$stage/paths"
[ -s "$manifest" ] || fail 'empty update archive'
lib="$candidate/usr/share/rpcd/ucode/lib/monkey-business"
version=$(timeout 5 xray version | head -n 1)
have_dig=0
if command -v dig >/dev/null; then have_dig=1; fi
cat > "$lib/update-check.uc" <<'UCODE'
	import { cursor } from "uci";
	import { domainName } from "./lib/corporate.uc";
	import { validateDohBackup } from "./generator/doh-backup.uc";
	let c = cursor(), pkg = "monkey-business", names = false;
	c.foreach(pkg, "corporate_tunnel", function(rule) { if (domainName(rule.address) != null) names = true; });
	if (names && ARGV[0] != "1") { warn("dig is required by existing corporate hostname rules\n"); exit(1); }
	let error = validateDohBackup(c.get_all(pkg, "dns"), function() { return ARGV[1]; });
	if (error != null) { warn(error + "\n"); exit(1); }
UCODE
ucode "$lib/update-check.uc" "$have_dig" "$version" || fail 'incompatible existing configuration'
helper=$candidate/usr/share/monkey-business/mb-incident-clock
# The helper returns 1 on an unconfirmed clock; an ABI/exec failure is fatal.
"$helper" >/dev/null || [ "$?" = 1 ] || fail 'incident-clock helper is not executable on this gateway'
need=$(du -sk "$candidate" | awk '{print $1}')
free=$(df -Pk / | awk 'END {print $4}')
ram=$(df -Pk "$stage" | awk 'END {print $4}')
[ "$free" -ge "$((need + backup_kib + 1024))" ] && [ "$ram" -ge "$((backup_kib + 4096))" ] ||
	fail 'not enough backup or installation space'

old_diagnostics=$(diagnostics_value) || fail 'cannot read committed diagnostics state'
journal_enabled=0
journal_running=0
if [ -x "$journal" ]; then
	if "$journal" enabled; then journal_enabled=1; fi
	root_journal=$(ubus -t 3 call service list '{"name":"mb-incident-log"}') || fail 'cannot read journal registration'
	if [ -n "$(printf '%s' "$root_journal" | jsonfilter -e '@["mb-incident-log"].instances.instance1')" ]; then
		[ -n "$(service_pid mb-incident-log instance1)" ] || fail 'journal is registered but not running'
		journal_running=1
	fi
fi
snapshot > "$stage/vpn-before"
: > "$changed"
: > "$created"
# Back up all originals before replacing any path.
while IFS= read -r path; do
	source=$candidate/$path
	mode=644
	if [ -x "$source" ]; then mode=755; fi
	if [ -f "/$path" ]; then
		if [ "$(file_meta owner-mode "/$path")" = "0:$mode" ] && cmp -s "$source" "/$path"; then continue; fi
		mkdir -p "$backup/${path%/*}"
		cp -p "/$path" "$backup/$path"
	fi
	printf '%s\n' "$path" >> "$stage/replace"
done < "$manifest"
if [ "$opt_in" = 1 ] && [ "$old_diagnostics" != 1 ]; then
	mkdir "$settings"
	cp -p "$config" "$backup/uci"
fi

if [ -s "$stage/replace" ]; then
	while IFS= read -r path; do
		source=$candidate/$path
		mode=644
		if [ -x "$source" ]; then mode=755; fi
		ensure_parent "/$path"
		printf '%s\n' "$path" >> "$changed"
		file_replace "$source" "/$path" "$mode"
	done < "$stage/replace"
	for entry in "$plugin" /usr/share/monkey-business/observer-daemon.uc \
		/usr/share/monkey-business/recovery-daemon.uc /usr/share/monkey-business/incident-log.uc; do
		ucode -c -o "$stage/entry.uo" "$entry" || fail "cannot compile $entry"
	done
	rpcd_touched=1
	if ! { restart_rpcd && wait_rpc; }; then fail 'rpcd failed to return with the new plugin'; fi
	observer_touched=1
	restart_observer_instance observer || fail 'observer did not respawn'
	recovery_touched=1
	restart_observer_instance recovery || fail 'recovery did not respawn'
fi

if [ -d "$settings" ]; then
	uci_touched=1
	apply_diagnostics || fail 'cannot enable diagnostics'
fi
if [ -s "$changed" ] || [ "$opt_in" = 1 ]; then
	journal_touched=1
	"$journal" enable || fail 'cannot enable journal init entry'
	recording=$(diagnostics_value) || fail 'cannot read journal setting after update'
	if [ "$recording" = 1 ]; then
		if [ -s "$changed" ]; then stop_journal || fail 'cannot stop old journal'; fi
		if [ -s "$changed" ] || [ "$journal_running" = 0 ]; then timeout 8 "$journal" start || fail 'journal did not start'; fi
		wait_new_pid mb-incident-log instance1 '' || fail 'journal did not stay running'
	fi
fi
snapshot > "$stage/vpn-after"
if ! { cmp -s "$stage/vpn-before" "$stage/vpn-after" && rpc_ok; }; then fail 'VPN baseline changed or RPC became unavailable'; fi
(umask 022; sh /usr/share/monkey-business/capture-setup.sh apply </dev/null) ||
	echo '   (owner capture endpoint unavailable; manual profile entry still works)'
# LuCI derives its resource URL version from the package database mtime.
# Publish it only after the release passed its health checks; never edit the database contents.
for stamp in /lib/apk/db/installed /usr/lib/opkg/status; do
	if [ -f "$stamp" ]; then
		refresh_luci_cache "$stamp" "$manifest" '' "$changed" || fail 'cannot refresh LuCI cache version'
		break
	fi
done
echo '>> updated; existing VPN, selected server and boot unchanged'
