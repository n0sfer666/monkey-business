# Corporate routing and VPN availability

Corporate gateways are configured on **Dashboard → Routing → Corporate tunnels**.
Use a public IPv4 address or an exact hostname and, optionally, a TCP/UDP port.
Choose **Direct, bypass VPN** for a connection such as RDP that must use the normal
uplink despite the VPN being on. It bypasses Xray, split rules and the kill switch
for that destination; other traffic is unchanged. **Via VPN** keeps health-based
fallback and the optional **Tunnel requires UDP** check. At most 32 rules are allowed.

The router uses its system DNS to refresh all eligible public IPv4 addresses
for a hostname. On lookup failure the last addresses remain for at most five
minutes after their TTL; the dashboard shows the DNS state and tuple conflicts.
An exact port wins over an all-ports rule. On the same IP and port, Direct wins
over Via VPN, then literal IP wins over a hostname, then list order breaks ties.
If a temporary Direct hostname shadows a literal VPN rule for the same tuple,
the literal rule resumes as soon as the DNS-derived address expires.
The router cannot distinguish two connections to the same IP and port by name.
For exact Direct names, router-managed DNS serves only installed A records
and no AAAA records. Client-side encrypted DNS and already cached IPs are not
controlled by the router. Internal-only names require the router's DNS to see
the name, and private or IPv6-only destinations are not supported.

**Done** validates and updates the draft; errors keep the editor open. **Save & Apply**
revalidates new or changed names and applies only routing mode, region, custom
lists and corporate rules. It retains the running server, credentials, DNS
settings and other runtime settings. During Apply, affected corporate proxy
flows are briefly blocked until the routing engines and durable state agree;
unrelated traffic and exact direct exceptions retain their scope. A failed Apply retains
the draft and reports the error; a lost response can be retried with the same request.
**Discard changes** restores the latest observed committed draft. Navigating away
from unapplied changes asks whether to stay or discard them.

Enabled corporate rules start direct after boot, explicit VPN activation or a new
outbound. Two successful health rounds allow VPN routing. Two failed HTTPS rounds
fall back to direct; two failed UDP rounds do so only for UDP-dependent rules.
An internal diagnostic error is unknown and retains the effective route. HTTPS and
UDP are independent. Automatic return to VPN respects a 60-second cooldown and
resets only matching original LAN connections; failure of that precise reset is
reported. Turning VPN off does not run network diagnostics.

**Check availability** starts a router-owned job for a node, subscription or all
nodes, including disabled nodes (maximum 200). Closing the progress dialog does not
cancel it; **Cancel check** does. HTTPS status, base latency/success count, UDP and
measurement age are separate. A failed check describes the diagnostic targets,
not the ability to run every possible application or corporate VPN.

Two HTTPS targets are checked in parallel, with TLS verification, no redirects,
expected status 200/204 and a 4096-byte response limit. UDP checks use two STUN
servers. The five best HTTPS candidates get one extra request. Base measurements
alone determine latency and success fraction. Results expire after five minutes
or changes to the node, method, boot or known network generation. The active VPN
health display is independent of these manual results. Up to 500 node records stay
in tmpfs for ten minutes independently of the four job histories. Cancelling an
unfinished extra request preserves the previous completed result and base timestamp.

**Sort** changes the draft within existing subscription/manual group positions;
disabled/manual nodes and the active subscription remain intact. **Apply priority**
saves only priority order and does not reconnect. **Save** in the node editor stages
its fields in LuCI; applying those ordinary editor/settings changes uses LuCI's
configuration Apply and may reconnect. Connect confirms the proposed server through
the VPN before changing the running outbound; no unconfirmed fallback is selected.

Availability targets are edited separately in **Settings** and applied with their
own scoped action. Read-only users can view safe status and results; they cannot
start/cancel checks, edit targets, read raw UCI, upload geo files or change routing.

## Compatibility and migration

The installation needs cgroup v2 with `cgroup.kill`, nft socket-cgroup support
(`kmod-nft-socket`), TPROXY, ucode fs/uci/socket, `curl` with CA certificates,
GNU `timeout`, `flock` and `conntrack`. Startup refuses missing isolation support.
The local qualified versions and hardware gate are in the [acceptance record](routing-availability-acceptance.md).

The procd `monkey-business-observer` service owns jobs, the sole 15-second health
observer and recovery. Installation removes the old cron watchdog entry; the old
watchdog command is a compatibility status check. Reload the LuCI page after an
upgrade: legacy ping RPCs return API v2 `deprecated`, not a fake TCP result. New RPCs
use typed server references, asynchronous availability jobs and scoped revisioned
routing/order/settings changes. Read-only UCI permission is removed; writers retain
editor access. Existing routing/priority is preserved until an explicit action. If an older installation has no applied snapshot, use an explicit Connect/enable to create a confirmed one; routing-only Apply refuses to guess it.

Subscriptions and downloads require HTTPS with certificate validation. Raw captured
subscriptions are private and must be sanitized before becoming test fixtures.
Corporate probes and installation on a real router require separate authorization.
