#!/bin/sh
# Remove only our interception table. An absent table is an idempotent success.
set -eu
MARK="${MB_FWMARK:-1}"
TABLE="${MB_RT_TABLE:-100}"
case "$MARK:$TABLE" in *[!0-9:]*) exit 1 ;; esac
if [ "${MB_KEEP_DNS:-0}" = 1 ]; then
 nft list chain inet monkey_business dns_input >/dev/null || exit 1
 nft list chain inet monkey_business dns_dnat >/dev/null || exit 1
 table=$(nft list table inet monkey_business) || exit 1
 # Keep the installed DNS rule and its corporate sets in the same transaction.
 {
  for chain in prerouting forward; do
   if printf '%s\n' "$table" | grep -Eq "^[[:space:]]*chain $chain \\{"; then
    printf 'delete chain inet monkey_business %s\n' "$chain"
   fi
  done
 } | nft -f - || exit 1
else
 tables=$(nft list tables) || exit 1
 if printf '%s\n' "$tables" | grep -qx 'table inet monkey_business'; then
  nft delete table inet monkey_business || exit 1
 fi
 tables=$(nft list tables) || exit 1
 if printf '%s\n' "$tables" | grep -qx 'table inet monkey_business'; then exit 1; fi
fi
rules=$(ip -4 rule show) || exit 1
if printf '%s\n' "$rules" | grep -Eq "fwmark (0x0*$MARK|$MARK) lookup $TABLE( |$)"; then
 ip -4 rule del fwmark "$MARK" lookup "$TABLE" || exit 1
fi
if routes="$(LC_ALL=C ip -4 route show table "$TABLE" 2>&1)"; then
	[ -z "$routes" ] || ip -4 route flush table "$TABLE" || exit 1
else
	case "$routes" in *'FIB table does not exist'*) ;; *) printf '%s\n' "$routes" >&2; exit 1 ;; esac
fi
echo "tproxy firewall flushed"
