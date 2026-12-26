#!/bin/sh
set -eu
cd /tmp/mb-direct-dns
export XRAY_LOCATION_ASSET=/usr/share/xray MB_NFT_COUNTER=counter
fixture_pid='' vless_pid='' collision_pid='' boot_pid=''
init=/etc/init.d/monkey-business
recovery=/usr/share/monkey-business/recovery-action.uc
cleanup() {
 status=$?
 set +e
 if [ -n "$boot_pid" ]; then kill "$boot_pid" 2>/dev/null; wait "$boot_pid" 2>/dev/null; fi
 if [ -e /usr/bin/xray.fixture-disabled ]; then mv /usr/bin/xray.fixture-disabled /usr/bin/xray; fi
 if [ "$status" -ne 0 ]; then
  tail -35 answer resolvers.log vless.log vless-access.log
  logread | tail -60
  nft list table inet monkey_business
 fi
 uci -q set monkey-business.global.enabled=0 && uci commit monkey-business
 timeout 15 "$init" stop >/dev/null 2>&1
 for pid in $collision_pid $vless_pid $fixture_pid; do kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; done
 ip netns del mb-dns-client 2>/dev/null
 ip netns del mb-dns-exit 2>/dev/null
 nft delete table inet mb_dns_test 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT TERM

fail() { echo "FAIL direct-dns: $*" >&2; exit 1; }
profile() { ucode /tmp/mb-native/test/native/direct-dns.uc "$@"; }
client() { ip netns exec mb-dns-client "$@"; }
exit_net() { ip netns exec mb-dns-exit "$@"; }
for side in lan wan; do
 case "$side" in lan) ns=mb-dns-client;; wan) ns=mb-dns-exit;; esac
 ip netns add "$ns"
 ip link add "mb-dns-$side" type veth peer name mb-peer
 ip link set mb-peer netns "$ns"
 ip link set "mb-dns-$side" up
 ip -n "$ns" link set lo up
 ip -n "$ns" link set mb-peer up
done
ip addr add 10.19.0.1/24 brd + dev mb-dns-lan
ip -n mb-dns-client addr add 10.19.0.2/24 dev mb-peer
ip addr add 198.18.0.1/24 dev mb-dns-wan
ip addr add 10.20.0.1/24 dev mb-dns-wan
for address in 198.18.0.2/24 198.18.0.3/24 198.18.0.5/24 10.20.0.2/24 8.8.4.4/32 8.8.8.8/32; do
 ip -n mb-dns-exit addr add "$address" dev mb-peer
done
for address in 8.8.4.4 8.8.8.8; do ip route add "$address/32" via 198.18.0.2 dev mb-dns-wan; done
for cidr in 198.18.0.0/24 10.20.0.0/24 8.8.4.4/32 8.8.8.8/32; do
 ip -n mb-dns-client route add "$cidr" via 10.19.0.1
done
ip -n mb-dns-exit route add 10.19.0.0/24 via 198.18.0.1
sysctl -qw net.ipv4.ip_forward=1
# Test-zone acceptance for synthetic veths only. Ingress :5301 intentionally
# reaches the project's own guard rather than being rejected first by fw4.
nft insert rule inet fw4 input iifname mb-dns-lan ip saddr 10.19.0.2 meta l4proto '{ tcp, udp }' th dport '{ 5300, 5301 }' accept
nft insert rule inet fw4 input iifname mb-dns-wan ip saddr 198.18.0.2 meta l4proto '{ tcp, udp }' th dport 5301 accept
nft insert rule inet fw4 forward iifname mb-dns-lan oifname mb-dns-wan ip daddr '{ 198.18.0.2, 198.18.0.3, 8.8.4.4 }' meta l4proto '{ tcp, udp }' th dport 53 accept
nft -f - <<'NFT'
table inet mb_dns_test {
 chain guard_probes {
  type filter hook input priority -1; policy accept;
  iifname "mb-dns-lan" ip saddr 10.19.0.2 tcp dport 5301 counter comment "raw LAN probe"
  iifname "mb-dns-wan" ip saddr 198.18.0.2 udp dport 5301 counter comment "raw WAN probe"
 }
 chain forward_fence {
  type filter hook forward priority -1; policy accept;
  iifname "mb-dns-lan" oifname "mb-dns-wan" ip daddr { 198.18.0.2, 198.18.0.3, 8.8.4.4 } meta l4proto { tcp, udp } th dport 53 counter accept
  iifname "mb-dns-lan" drop
 }
}
NFT
printf '10.20.0.2 bootstrap.fixture.test next-bootstrap.fixture.test\n' >> /etc/hosts
cat >vless.json <<'JSON'
{
 "log":{"access":"/tmp/mb-direct-dns/vless-access.log","loglevel":"warning"},
 "inbounds":[{"listen":"10.20.0.2","port":14080,"protocol":"vless","settings":{"clients":[{"id":"11111111-2222-3333-4444-555555555555"}],"decryption":"none"}}],
 "routing":{"rules":[
  {"type":"field","domain":["full:doh.fixture.test"],"port":18445,"outboundTag":"doh"},
  {"type":"field","ip":["198.18.0.5"],"port":18445,"outboundTag":"doh"},
  {"type":"field","domain":["full:backup.fixture.test"],"port":443,"outboundTag":"backup"},
  {"type":"field","ip":["8.8.8.8"],"port":443,"outboundTag":"backup"}
 ]},
 "outbounds":[{"tag":"deny","protocol":"blackhole"},
  {"tag":"doh","protocol":"freedom","sendThrough":"198.18.0.2","settings":{"redirect":"198.18.0.5:18445","finalRules":[{"action":"allow","ip":["198.18.0.5/32"]}]}},
  {"tag":"backup","protocol":"freedom","sendThrough":"198.18.0.2","settings":{"redirect":"8.8.8.8:443","finalRules":[{"action":"allow","ip":["8.8.8.8/32"]}]}}
 ]
}
JSON
ip netns exec mb-dns-exit ./fixture >resolvers.log 2>&1 & fixture_pid=$!
ip netns exec mb-dns-exit /usr/bin/xray run -c vless.json >vless.log 2>&1 & vless_pid=$!
timeout 10 /etc/init.d/rpcd restart

# Do not count a dropped/unreachable negative receiver as evidence of isolation.
expect_dns() {
 address=$1 name=$2 kind=$3 transport=$4 expected=$5 phase=$6 budget=${7:-3} port=${8:-53}
 case "$transport" in udp) proto=+notcp;; tcp) proto=+tcp;; esac
 rc=0
 client dig -r "@$address" -p "$port" "$name.fixture.test." "$kind" "$proto" +noedns +tries=1 "+time=$budget" >answer 2>&1 || rc=$?
 status=$(awk '/status:/{gsub(/,/, "", $6); print $6; exit}' answer)
 result=$(awk '/^;; ANSWER SECTION:/{a=1; next} a&&!NF{exit} a{printf "%s%s", sep, $5; sep=","}' answer)
 elapsed=$(awk '/^;; Query time:/{print $4; exit}' answer)
 printf 'QUERY phase=%s name=%s type=%s via=%s status=%s answer=%s ms=%s rc=%s\n' "$phase" "$name" "$kind" "$transport" "${status:-none}" "${result:-none}" "${elapsed:-none}" "$rc"
 case "$expected" in
  timeout) [ "$rc" = 9 ] && [ -z "$status" ] || fail "expected timeout: $phase/$name";;
  denied) [ -z "$result" ] || fail "unexpected address: $phase/$name";;
  nxdomain) [ "$rc:$status:$result" = '0:NXDOMAIN:' ] || fail "expected NXDOMAIN: $phase/$name";;
  nodata) [ "$rc:$status:$result" = '0:NOERROR:' ] || fail "expected NODATA: $phase/$name";;
  *) [ "$rc:$status:$result" = "0:NOERROR:$expected" ] || fail "wrong address: $phase/$name";;
 esac
}
lan() { expect_dns 10.19.0.1 "$@"; }
fixed_udp() {
 client dig -r -b '10.19.0.2#41053' @10.19.0.1 "$1.fixture.test." A +short +noedns +tries=1 +time=2 |
  grep -qx "$2" || fail "reused UDP tuple failed after DNS cutover: $1"
}
redirect() { nft list chain inet monkey_business dns_dnat | grep -F "redirect to :$1"; }
redirect_hits() { redirect "$1" | grep -Eq 'counter packets [1-9][0-9]* bytes [0-9]+'; }
observe() { grep -Eq "RESOLVER $1 name=$2\.fixture\.test type=$3 down=$4" resolvers.log || fail "missing $1/$2 query"; }
no_contact() { if grep -Eq "RESOLVER ($1) name=($2)\.fixture\.test " resolvers.log; then fail "unexpected $1 contact: $2"; fi; }
open_conflict() {
 ./fixture occupy "$1" >collision.log 2>&1 & collision_pid=$!
 for _ in $(seq 1 40); do
  if grep -Fq "OCCUPIED 0.0.0.0:$1" collision.log; then return; fi
  ucode -e 'require("socket").poll(50);'
 done
 fail "could not occupy port $1"
}
close_conflict() { kill "$collision_pid"; wait "$collision_pid" 2>/dev/null || true; collision_pid=''; }

expect_dns 198.18.0.2 protected-control A udp 198.18.0.2 receiver-control
expect_dns 198.18.0.3 protected-control AAAA tcp 2001:db8::3 receiver-control
# Positive TLS receiver controls directly from router; actual protected queries
# must instead arrive from the synthetic VLESS egress source (198.18.0.2).
# Unpadded base64url DNS wire query for protected-control.fixture.test. IN A.
wire=AAABAAABAAAAAAAAEXByb3RlY3RlZC1jb250cm9sB2ZpeHR1cmUEdGVzdAAAAQAB
curl --disable --noproxy '*' -fsS --max-time 3 --resolve doh.fixture.test:18445:198.18.0.5 "https://doh.fixture.test:18445/dns-query?dns=$wire" -o /dev/null
curl --disable --noproxy '*' -fsS --max-time 3 "https://8.8.8.8/dns-query?dns=$wire" -o /dev/null
for resolver in direct reserve doh doh-backup; do observe "$resolver" protected-control '(1|28)' false; done

profile legacy
ubus call monkey-business dns_validate '{"direct_dns":"198.18.0.2","direct_dns_backup":"10.19.0.255"}' |
 grep -q invalid_direct_dns_backup || fail 'accepted directed LAN broadcast as DNS reserve'
ubus call monkey-business dns_validate '{"direct_dns":"198.18.0.2","direct_dns_backup":"198.18.0.3","tproxy_port":"5301"}' |
 grep -q direct_dns_port_conflict || fail 'accepted draft TPROXY/DNS port conflict'
timeout 22 "$init" reload
if profile dns-pid; then fail 'legacy activated independent DNS'; fi
# A direct invocation cannot turn an unapplied opt-in into DNS service state.
timeout 10 /etc/init.d/monkey-business-dns start >/dev/null 2>&1 || true
if profile dns-pid; then fail 'resolver started without opt-in'; fi
lan local10 A udp 198.18.0.2 legacy
lan protected10 A tcp 198.18.0.5 legacy
lan alias10 A tcp 198.18.0.2 legacy
lan nx10 A udp nxdomain legacy
lan empty10 A tcp nodata legacy
lan txt10 TXT udp nodata legacy
for n in $(seq 101 124); do lan "local$n" A udp 198.18.0.2 legacy-cold; echo "$elapsed"; done >legacy-queries
redirect_hits 5300
profile configured-collision

open_conflict 5301
profile collision
close_conflict
redirect 5300
lan protected11 A udp 198.18.0.5 legacy-after-collision
fixed_udp 'local12' '198.18.0.2'
profile split
fixed_udp 'local22' '198.18.0.2'
resolver_pid=$(profile dns-pid)
lan local20 A udp 198.18.0.2 split
lan local21 AAAA tcp 2001:db8::2 split
lan private20 A tcp 198.18.0.2 split
lan bootstrap A udp 10.20.0.2 split
lan bootstrap-neighbor A udp 198.18.0.5 split
lan custom20 A udp 198.18.0.5 split
lan protected20 AAAA tcp 2001:db8::5 split
lan alias20 A tcp 198.18.0.2 split
lan alias21 CNAME udp nodata split
lan txt20 TXT udp nodata split
lan nx20 A udp 198.18.0.3 split
lan empty20 A tcp 198.18.0.3 split
expect_dns 8.8.4.4 corp53 A udp 198.18.0.4 split
expect_dns 8.8.4.4 corp54 A tcp 198.18.0.4 split
expect_dns 10.19.0.1 local23 A tcp timeout raw-lan-listener 1 5301
rc=0
exit_net dig -r -b 198.18.0.2 @198.18.0.1 -p 5301 local24.fixture.test. A +short +tries=1 +time=1 >answer || rc=$?
[ "$rc" = 9 ] || fail 'WAN traffic to the project DNS listener was not dropped'
for side in LAN WAN; do
 nft list chain inet mb_dns_test guard_probes | grep -Eq "counter packets [1-9][0-9]* bytes [0-9]+ comment \"raw $side probe\""
done
./fixture relay-root
./fixture relay-unprivileged
nft list chain inet monkey_business_dns_guard output | grep -Eq 'counter packets [1-9][0-9]* bytes [0-9]+ reject'
redirect_hits 5301
nft list chain inet monkey_business dns_input
for n in $(seq 201 224); do lan "local$n" A udp 198.18.0.2 opt-in-cold; echo "$elapsed"; done >opt-in-queries
p95() { grep -Ex '[0-9]+' "$1" | sort -n | awk 'NR==23 {p=$1} END {if (NR!=24) exit 1; print p}'; }
legacy_p95=$(p95 legacy-queries); new_p95=$(p95 opt-in-queries)
awk -v old="$legacy_p95" -v actual="$new_p95" 'BEGIN {delta=old*.2; if(delta<20) delta=20; printf "P95 synthetic cold DIRECT baseline=%dms opt-in=%dms limit=%.1fms\n", old, actual, old+delta; exit actual>old+delta}'

# A real conflicting TPROXY listener fails the candidate after config generation.
open_conflict 12349
profile rollback
close_conflict
redirect 5301
lan local30 A udp 198.18.0.2 rollback
lan protected30 A tcp 198.18.0.5 rollback
resolver_pid=$(profile dns-pid)
old_vpn=$(profile vpn-pid)
timeout 22 ucode "$recovery" 1 "$(profile fence)"
for n in $(seq 1 80); do
 vpn=$(profile vpn-pid || true)
 if [ -n "$vpn" ] && [ "$vpn" != "$old_vpn" ]; then break; fi
 ucode -e 'require("socket").poll(50);'
done
[ -n "$vpn" ] && [ "$vpn" != "$old_vpn" ] || fail 'VPN restart did not replace real PID'
[ "$(profile dns-pid)" = "$resolver_pid" ] || fail 'unchanged DNS restarted with VPN'
lan protected40 A udp 198.18.0.5 restart

# Actual VLESS transport failure while both procd processes are still running.
exit_net nft -f - <<'NFT'
table inet mb_dns_vless_fault {
 chain input {
  type filter hook input priority filter; policy accept;
  ip daddr 10.20.0.2 tcp dport 14080 counter drop
 }
}
NFT
lan protected41 A udp denied vless-down 2
lan local41 A udp 198.18.0.2 vless-down
exit_net nft list chain inet mb_dns_vless_fault input | grep -Eq 'counter packets [1-9][0-9]* bytes'
exit_net nft delete table inet mb_dns_vless_fault
[ "$(profile dns-pid)" = "$resolver_pid" ] || fail 'DNS resolver changed on VLESS failure'
lan protected42 A udp 198.18.0.5 vless-recovered

# Both DoH endpoints are real TLS destinations, with distinct answer markers.
touch doh-down
lan protected50 A tcp 198.18.0.8 doh-reserve 6
lan local50 A udp 198.18.0.2 doh-reserve
touch doh-backup-down
lan protected51 A udp denied both-doh-down 6
lan private51 AAAA tcp 2001:db8::2 both-doh-down
rm doh-down doh-backup-down
observe doh protected50 1 true
observe doh-backup protected50 1 false
no_contact doh-backup 'protected20|protected30|protected40'

touch direct-down
lan local60 A udp 198.18.0.3 direct-reserve
lan private60 AAAA tcp 2001:db8::3 direct-reserve
lan protected60 A udp 198.18.0.5 direct-reserve
touch reserve-down
lan local61 A udp timeout both-direct-down
lan private61 AAAA tcp timeout both-direct-down
lan protected61 A udp 198.18.0.5 both-direct-down
rm reserve-down

# The real automated down action intentionally leaves only DNS interception.
timeout 22 ucode "$recovery" stop "$(profile fence)"
if profile vpn-pid; then fail 'auto-down left the VPN health listener'; fi
[ "$(profile dns-pid)" = "$resolver_pid" ] || fail 'DNS resolver changed on auto-down'
redirect 5301
nft list chain inet monkey_business dns_input
for chain in prerouting forward; do
 if nft list chain inet monkey_business "$chain" >/dev/null 2>&1; then fail "auto-down retained VPN $chain"; fi
done
if ip rule show | grep -q 'fwmark 0x1 lookup 100'; then fail 'auto-down retained VPN ip rule'; fi
expect_dns 198.18.0.2 local70 A udp 198.18.0.3 auto-down
lan private70 AAAA tcp 2001:db8::3 auto-down
lan bootstrap AAAA tcp 2001:db8::3 auto-down
open_conflict 15354
lan protected70 A udp denied auto-down 2
lan custom70 A tcp denied auto-down 2
nft list chain inet monkey_business_dns_guard input | grep -Eq 'counter packets [1-9][0-9]* bytes [0-9]+ drop'
close_conflict
expect_dns 8.8.4.4 corp70 A udp 198.18.0.4 auto-down
rm direct-down
observe reserve bootstrap 28 false
no_contact 'doh|doh-backup' 'protected70|custom70'
# Recovery retry invokes the installed, real rpcd plugin and candidate probe.
timeout 40 ucode "$recovery" retry "$(profile fence)"
profile vpn-pid
[ "$(profile dns-pid)" = "$resolver_pid" ] || fail 'retry restarted unchanged DNS'
redirect 5301
lan protected71 A tcp 198.18.0.5 retry

profile bootstrap
lan next-bootstrap A udp 10.20.0.2 bootstrap-replaced
lan bootstrap A udp 198.18.0.5 bootstrap-replaced
profile doh
lan local80 A tcp 198.18.0.5 doh-mode
lan private80 AAAA tcp 2001:db8::5 doh-mode
lan bootstrap A udp 10.20.0.2 doh-mode
# Exercise the actual Off RPC, followed by the normal init boot/reconcile entry.
cp /etc/monkey-business/xray-dns.json dns-before-boot
result=$(timeout 15 ubus call monkey-business service_toggle '{"enabled":false}')
printf '%s\n' "$result" | grep -Eq '"enabled":[[:space:]]*false'
if printf '%s\n' "$result" | grep -q '"error"'; then fail "$result"; fi
if profile dns-pid || profile vpn-pid || nft list table inet monkey_business >/dev/null 2>&1 ||
 nft list table inet monkey_business_dns_guard >/dev/null 2>&1; then fail 'Off retained runtime'; fi
expect_dns 198.18.0.2 protected-off A udp 198.18.0.2 off-no-intercept
uci set monkey-business.global.enabled=1
uci commit monkey-business
# Reject even before the candidate config can be rendered or submitted to procd.
mv /usr/bin/xray /usr/bin/xray.fixture-disabled
if timeout 12 "$init" boot >boot-invalid.log 2>&1; then fail 'boot accepted unavailable Xray'; fi
mv /usr/bin/xray.fixture-disabled /usr/bin/xray
grep -q 'direct_dns_backup_xray_unsupported' boot-invalid.log
nft list chain inet monkey_business dns_startup
lan protected-invalid-boot A udp timeout blocked-boot 1
# Both engines submit, but an occupied independent listener must roll boot back
# to DNS-only denial without publishing a candidate or retaining VPN hooks.
cp /etc/monkey-business/applied.json applied-before-boot
# Simulate a persisted config after an unclean power loss: no process owns it.
(umask 077; cp dns-before-boot /etc/monkey-business/xray-dns.json)
open_conflict 5301
timeout 22 "$init" boot >boot.log 2>&1 & boot_pid=$!
for _ in $(seq 1 50); do
 if nft list chain inet monkey_business dns_startup >/dev/null 2>&1; then break; fi
 ucode -e 'require("socket").poll(50);'
done
nft list chain inet monkey_business dns_startup
lan protected-boot-collision A udp timeout blocked-boot 1
if wait "$boot_pid"; then fail 'blocked DNS unexpectedly started at boot'; fi
boot_pid=''
grep -q 'direct_dns_not_ready' /tmp/mb-runtime/routing-error.json
cmp applied-before-boot /etc/monkey-business/applied.json
cmp dns-before-boot /etc/monkey-business/xray-dns.json
if profile dns-pid || profile vpn-pid || nft list chain inet monkey_business prerouting >/dev/null 2>&1 ||
 ip rule show | grep -q 'fwmark 0x1 lookup 100' || [ -e /tmp/mb-runtime/startup.json ]; then
 fail 'boot rollback retained VPN or candidate DNS runtime'
fi
nft list chain inet monkey_business dns_startup
if timeout 12 ucode "$recovery" 1 "$(profile fence)"; then fail 'recovery activated VPN without a verified DNS listener'; fi
profile collision
nft list table inet monkey_business_dns_guard
nft list chain inet monkey_business dns_startup
if profile vpn-pid || profile dns-pid; then fail 'failed retry left a candidate process'; fi
lan protected-after-boot A tcp timeout blocked-boot 1
close_conflict
echo 'PASS failed boot kept DNS-only denial and the previous applied snapshot'
timeout 22 "$init" boot
profile vpn-pid
profile dns-pid
redirect 5301
lan local81 A udp 198.18.0.5 boot
lan bootstrap A udp 10.20.0.2 boot
fixed_udp 'local82' '198.18.0.5'
profile legacy
fixed_udp 'local92' '198.18.0.2'
if profile dns-pid; then fail 'opt-out retained independent DNS'; fi
lan local90 A udp 198.18.0.2 opt-out
redirect_hits 5300

for name in local60 private60 local61 private61 local70 private70; do observe direct "$name" '(1|28)' true; done
for name in local60 private60 local70 private70 nx20 empty20; do observe reserve "$name" '(1|28)' false; done
for name in local61 private61; do observe reserve "$name" '(1|28)' true; done
no_contact 'direct|reserve' 'protected[0-9]+|custom[0-9]+|bootstrap-neighbor|local80|private80|local81|doh|backup'
no_contact 'doh|doh-backup' 'local(20|21|30|41|50|60|61|70)|private(20|51|60|61|70)|alias20|nx20|empty20|corp(53|54|70)|next-bootstrap'
no_contact reserve 'local(20|21|20[1-9]|21[0-9]|22[0-4])|private20'
if grep -Eq 'name=(alias21|txt20)\.fixture\.test type=(5|16) ' resolvers.log; then fail 'non-IP query escaped'; fi
if grep -E 'RESOLVER doh(-backup)? ' resolvers.log | grep -v 'name=protected-control\.fixture\.test ' | grep -vq 'peer=198\.18\.0\.2:'; then
 fail 'DoH query escaped VLESS exit'
fi
grep -Eq 'tcp:doh\.fixture\.test:18445.*\[doh\]' vless-access.log
grep -Eq 'tcp:8\.8\.8\.8:443.*\[backup\]' vless-access.log
cat legacy-queries opt-in-queries
printf 'PASS native direct-dns: legacy, scoped reserve, TLS DoH pair, real Apply/rollback/restart/down/retry/Off/boot\n'
