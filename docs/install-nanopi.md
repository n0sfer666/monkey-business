# Installing monkey-business on a NanoPi R2S

**English** | [Русский](install-nanopi.ru.md)

A detailed, step-by-step walkthrough for getting the VPN client running on a **NanoPi R2S**
(RK3328, aarch64) that **already runs ImmortalWrt/OpenWrt** and is reachable over SSH.

If you still need to flash ImmortalWrt to the SD card and bring up the network, do that first
(see the ImmortalWrt docs for `rockchip/armv8` / NanoPi R2S) and come back here.

> Throughout, `<router-ip>` is your R2S LAN address (the ImmortalWrt/OpenWrt default is usually
> `192.168.1.1`), and the
> commands prefixed with `#` run **on the router** (via `ssh root@<router-ip>`), while the rest run
> on your dev machine in the repo checkout.

---

## 0. Prerequisites & sanity checks

On the router, confirm the platform and free space — geo databases need ~30 MB and Xray ~25 MB:

```sh
# uname -m            # expect: aarch64
# cat /etc/openwrt_release | grep -E 'ARCH|RELEASE'
# df -h /             # need ~80–100 MB free for xray-core + geo .dat
# nft --version       # fw4/nftables present (modern ImmortalWrt has it)
```

If the overlay is tight, geo `.dat` are downloaded at runtime (not bundled), so the package itself
is small — but xray-core + the two `.dat` are the bulk of the footprint.

---

## 1. Install the runtime dependencies

The app needs these packages on the router:

| Package | Why |
|---------|-----|
| `xray-core` | the proxy engine |
| `kmod-nft-tproxy` | TPROXY support in nftables (fw4) |
| `rpcd-mod-ucode` | runs the ucode rpcd plugin |
| `ucode-mod-uci`, `ucode-mod-fs` | UCI + filesystem access from ucode |
| `curl` | subscription fetch (captures the `Subscription-Userinfo` traffic header) |

`scripts/deploy-vm.sh` installs these automatically (Section 2). To do it by hand:

```sh
# apk update
# apk add xray-core kmod-nft-tproxy rpcd-mod-ucode ucode-mod-uci ucode-mod-fs curl
```

(On older opkg-based builds use `opkg update && opkg install …`.)

---

## 2. Deploy the application files

**First installation: `make deploy`.** From the repo checkout:

```sh
make setup HOST=root@<router-ip>  # once: Docker images, JS deps, SSH key on the router
make deploy HOST=root@<router-ip>
```

The installer refuses to overwrite an existing Monkey Business installation. For a configured
gateway, use a trusted SSH key and run:

```sh
make update HOST=root@<router-ip>
make update HOST=root@<router-ip> DIAGNOSTICS=1  # explicitly start the SD journal
```

Update runs `lint`, `check` and `test-unit` before connecting to the router. It does not install
packages, reapply the VPN config or change DNS, firewall rules, or the selected server. It
reloads only RPC and the relevant observer, recovery and journal processes. If verification
fails, it restores the previous files and journal setting. On incomplete rollback it prints
the path to the private backup in `/tmp`; preserve it and do not retry blindly.

Use `MB_PORT` if SSH does not use port 22. `MB_PASS` and `MB_SKIP_CHECKS` apply only to initial
installation, not update. Keep the target in your SSH known hosts.

`<router-ip>` is the router's LAN address — usually `192.168.1.1` (private `192.168.x.x`). Double-check
it: `191.168.x.x` is a *public* internet address, not your LAN, and will fail with
`Connection closed … / lost connection`.

`make setup` needs only Docker Desktop and Apple's command-line tools. It builds the check and
tool images, installs ESLint/Prettier into `node_modules`, and adds your SSH key to
`/etc/dropbear/authorized_keys` (asking for the root password once). The Russian LuCI catalog
(`po2lmo`) and the incident clock helper are built in Docker during deploy. `MB_PO2LMO`,
`MB_CLOCK_BIN` and `MB_CLOCK_CC` are optional overrides for your own tools.

What this does:

- Stages the files and copies them to the right paths:
  - rpcd plugin → `/usr/share/rpcd/ucode/monkey-business.uc` (+ `lib/monkey-business/` from `src/`),
  - LuCI views → `/www/luci-static/resources/view/monkey-business/`, menu + ACL,
  - `/etc/config/monkey-business` (UCI), `/etc/init.d/monkey-business` (procd),
  - firewall scripts → `/usr/share/monkey-business/firewall/`, geo script → `/usr/share/monkey-business/geo.sh`,
  - NIC firmware → `nicfw.sh` + `firmware/rtl8153b-2.fw`, its watchdog → `nicwatch.sh`,
    shared downloader → `fetch.sh`,
  - watchdog → `/etc/init.d/monkey-business-observer` + observer/recovery/job helpers, bypass-set builder →
    `ruset.sh`.
- **Checks runtime deps** (`xray-core`, `kmod-nft-tproxy`, `kmod-nft-socket`, `ucode-mod-socket`,
  `coreutils-timeout`, `flock`, `conntrack`, `curl`, and the ucode/rpcd modules) and installs
  missing ones before placing application files. Install `bind-dig` separately before adding
  corporate hostname rules; IPv4 rules do not require it.
- **Installs NIC firmware v1** (`nicfw.sh apply`) when the `r8152` driver is present — see Section 9.
- **Registers NIC/subscription cron and enables the procd observer** and enables `cron` — idempotent, so re-deploys don't duplicate
  them: `monkey-business-observer` (procd, Section 8) and `* * * * * …/nicwatch.sh` (USB NIC
  stall safety net, Section 9). It also enables the `mb-boothealth` init script and **deletes** the
  obsolete `*/5 … boothealth.sh beat` line if an older deploy left it behind — that heartbeat forced
  288 flushes a day into the same LBAs and wore SD cards out in about two weeks.
- **Downloads the geo databases** if `/usr/share/xray/{geoip,geosite}.dat` are missing, then builds
  the kernel bypass sets (`ruset.sh build`). Neither is fatal: if the download fails you can still
  do it later from the UI, and without the sets local traffic simply goes direct *through* Xray.
- Restarts `rpcd` and verifies the ubus object registered:
  `>> OK: ubus-объект monkey-business зарегистрирован`.

> This is currently the **only** way to install: `scripts/package.sh` is a stub that always exits
> non-zero, so there is no `.ipk` to build yet (the "Alternative" below is a placeholder for when
> there is).

> **Do not set `MB_UBUS_RESPAWN=1` for real hardware.** That flag (used only by `make dev`
> for the QEMU dev VM) force-respawns `ubusd`/`rpcd` to work around an emulator bug. The R2S doesn't
> need it and you don't want to kill `ubusd` on a live router.

> **Deploying from macOS:** `deploy-vm.sh` already strips AppleDouble `._*` files
> (`COPYFILE_DISABLE=1`). If you ever copy files to the router by other means, make sure no `._*`
> end up under `/usr/share/rpcd/ucode/` — rpcd-mod-ucode tries to compile them and errors out.

`make setup` installs the SSH key, so deploy and update need no password. Do not use
`ssh-copy-id`: Dropbear on OpenWrt reads `/etc/dropbear/authorized_keys`, not `~/.ssh`.

Verify the backend is up:

```sh
# ubus call monkey-business status
# ucode -R - < /usr/share/rpcd/ucode/monkey-business.uc   # must exit cleanly (syntax sanity)
```

### Alternative: install an `.ipk`

If you built a package (`make package` with an `MB_SDK_DIR` SDK — still being wired up), copy it
over and install:

```sh
# apk add ./monkey-business_*.ipk        # or: opkg install ./monkey-business_*.ipk
```

---

## 3. Download the geo databases

Xray will not start without `geoip.dat` and `geosite.dat`. Easiest from LuCI:

**LuCI → Services → monkey-business VPN → Dashboard → Update geo databases.**

It downloads from Loyalsoldier/v2ray-rules-dat (or your custom URLs), validates each file with a
real `xray -test`, and installs them into `/usr/share/xray/`. The download (~30 MB) runs in the
background and the UI polls for completion.

From the shell instead:

```sh
# sh /usr/share/monkey-business/geo.sh download
# ls -la /usr/share/xray/geoip.dat /usr/share/xray/geosite.dat
```

---

## 4. Add servers

In **LuCI → … → Servers**:

- **Subscription:** *+ Add subscription*, paste your provider URL, *Add & fetch*. Servers are
  imported (format auto-detected: base64 list, URI list or xray-JSON with VLESS and Hysteria 2 outbounds); if the fetch fails, nothing is saved. On a fresh
  install the new subscription replaces the empty default one as the active one. The list order is your priority — drag to
  reorder; the first server is the active one. Re-fetch preserves your manual order.
  More than one provider: add another — see [§10](#10-multiple-subscriptions).
- **Manual:** add a `vless://…` (Reality/VLESS/XHTTP) or `hysteria2://…` (`hy2://` alias) server.

Both protocols share one list — the protocol is a property of the server, so priority is the list
order and failover walks the candidates across protocols.

**hysteria2 needs a separate client.** It is not in the OpenWrt feeds, so install it with a button:
**Dashboard → hysteria2 client → Install / update hysteria** (the download runs in the background
and the UI polls for status). Until it is installed, turning on with a hysteria server fails
explicitly — deliberately: Xray would otherwise come up with its outbound pointing at a dead port
behind a live kill-switch, which from the outside looks like "the internet is gone". From the
shell: `sh /usr/share/monkey-business/hysteria.sh install`, check with `… hysteria.sh status`.
VLESS/Reality works without it.

Expect the install to take about a minute: the checksum is collected first, from the release
`hashes.txt` on every mirror, and the 21MB binary is only fetched once the mirrors agree on it. A
mirror that accepts the connection and then stalls is dropped after ~20 seconds instead of holding
the whole timeout, so `installing…` should not sit there for many minutes — if it does, the router
has no route to any mirror at all. Mirrors that disagree on the checksum cancel the install: the
binary runs as root, so an unverifiable one is not worth having.

The client runs as a second procd instance of the same service (it lives and dies with the tunnel),
listens on socks `127.0.0.1:10810`, and Xray dials into it as its outbound — routing, DNS and the
kill-switch stay exactly the ones VLESS uses.

Your subscription token and server UUIDs are stored in UCI (root-only) and masked in the UI — keep
them out of logs and issues.

---

## 5. Configure routing (Dashboard + Settings)

**LuCI → … → Dashboard → Split.** The split itself lives on the Dashboard, because it changes the
firewall as well as the Xray config; the panel lists what the current pair actually enables (✓/✗).

- **Routing mode** — `Bypass local`: your local region (RU/CN/IR) and private addresses go direct,
  everything else through the tunnel. Other modes: `Only blocked via VPN` (gfwlist) and
  `Everything via VPN` (global). `Only blocked via VPN` uses a ready blocked list only for CN
  (`geosite:gfw`, present in the default Loyalsoldier geosite.dat — keep it if you set a custom
  geosite URL); for RU/IR/Other only your **Via VPN** list goes through the tunnel, the rest is
  direct. Outside `Bypass local` there is no `geoip:<region> → direct` rule
  at all, and the kernel bypass sets are dropped with it.
- **Local region** — which region is treated as "local" for direct routing and for the DNS split.
  Pick **`Other`** if your region has no geo preset: there is no predefined local geo-category, so
  you drive the split yourself via the custom **Direct (bypass VPN)** / **Via VPN** lists on the
  Dashboard. Private addresses stay direct, and everything not in your lists follows the
  **Routing mode** default (bypass-local → tunnel, gfwlist → direct, global → tunnel).

**LuCI → … → Settings** keeps everything else; sensible defaults are pre-filled:

- **Kill-switch** — fail-closed (default on): LAN traffic to non-local destinations is dropped, not
  leaked direct, whenever it isn't carried by the tunnel (Xray down, a rule gap, or non-proxied
  traffic like ICMP). Disable for a direct fallback when the tunnel is down (less safe).
  Local-region and private traffic are unaffected. Implemented as an nftables `forward` leak-guard
  (`scripts/firewall/apply.sh`).
- **Block IPv6** — on by default, so client traffic can't leak around the IPv4 tunnel.
- **TPROXY port** — change only on a conflict (default `12345`).
- **DNS** — `Split` resolves local-region domains directly and the rest over DoH in the tunnel;
  `All over DoH` sends everything over DoH.
- **Anti-DPI** — uTLS fingerprint + optional XHTTP padding.

Custom per-domain/IP overrides (in every routing mode) live on the **Dashboard** as two lists:
*Direct (bypass VPN)* and *Via VPN* — one entry per line: `domain`, `IP/CIDR`, `geosite:NAME` or
`geoip:NAME`. User rules take priority over the selected mode preset; changing the preset keeps
both lists intact. Corporate rules have higher priority than these lists.

When Via VPN contains domains or geo lists, the RU kernel bypass for TCP/UDP is disabled so Xray can apply
these exceptions, including domains that resolve to RU addresses. IP/CIDR-only lists retain it. Other protocols keep the existing geo bypass. TCP/UDP routing then
depends on Xray; with the kill-switch enabled it is blocked while Xray is down.

Press **Save & Apply**.

---

## 6. Connect & verify

**Dashboard → Turn on.** The status goes *Starting…* → *Connected* once Xray is up (the UI polls
and surfaces errors instead of hanging).

Connecting is not blind: the servers are tried **in list order**, each on a throwaway Xray instance
that must actually carry traffic, and the first one that works becomes the selected server. Reorder
the list to express your preference — a dead entry near the top is skipped rather than connected to.

Probing is not free, though: each candidate costs up to ~10 s, the whole list is tried, and there is
no cap. With many servers and most of them dead, *Turn on* can therefore exceed the ubus timeout and
surface an error instead of a graceful fallback. Keep known-dead servers out of the list, or put a
reliable one first.

Verify the exit path:

- **Dashboard → Check exit IP** — queries api.ip.sb *through the split rules*. The result shows
  the external IP and country for that route; a direct exception can return your ISP's IP.
  Lookup errors explain whether the request timed out, the service refused it, or its response
  was invalid. An unsuccessful IP lookup does not by itself mean that the VPN is down.
- From the shell:
  ```sh
  # ubus call monkey-business check_exit '{}'
  # pidof xray && echo "xray running"
  # nft list table inet monkey_business        # TPROXY ruleset present
  # logread | grep -iE 'xray|monkey-business'  # runtime logs
  ```
- From a **LAN client** (the real test — this box is your gateway): browse to a foreign site and
  check the observed IP; a local-region site should still report your real IP.

### Keep an incident log across reboots

The on-device journal is off by default, including on upgrade. To enable it explicitly as root over SSH:

```sh
uci set monkey-business.diagnostics=diagnostics
uci set monkey-business.diagnostics.enabled=1
uci commit monkey-business
/etc/init.d/mb-incident-log restart
```

Read `/usr/local/monkey-business/diagnostics/events-YYYY-MM-DD.jsonl` as root. Each file
covers one local event date, up to 512 KiB. The collector keeps today and the previous 29
local dates and removes older daily files even without new events. The 16 MiB total budget
includes the closure marker and any existing `events.jsonl` and `events.jsonl.1`; the old
files are not modified or deleted automatically. At a limit the collector skips new rows
instead of evicting retained history. It pauses both writes and cleanup until the router
confirms its clock. Ordinary `logread` remains available.
Recording resumes once the kernel reports current clock synchronization. This also works
when the router was already synchronized before installation. The Linux/aarch64 helper is
built off-device, in Docker by default (`MB_CLOCK_CC` or `MB_CLOCK_BIN` override it); it never sets the time.
On older BusyBox, a previously confirmed, continuous clock can continue for up to
8192 seconds between confirmations. A clock step immediately stops both writes and cleanup.

The journal contains selected system, link, VPN, DNS, recovery and RPC events, not connection
logs or query names. To stop both recording and retention cleanup, set `enabled=0`, commit
and restart only `mb-incident-log`. A power loss or read-only filesystem can still lose
recent events; storage failures are reported in `logread` and do not change the VPN.

### Backup DoH and recurrent DNS failures

**Settings → DNS → Backup DoH** is opt-in and needs Xray 26.10.31 or newer. The primary
stays unchanged. If it returns no IP for an external name, Xray tries Google Public DNS
(`https://8.8.8.8/dns-query`) through the VPN; the default budget is four seconds for each
attempt. A shorter client deadline may expire first. A tunnel failure does not send external
queries to Direct DNS; local split and VPN-bootstrap names never use the Google backup.

If DNS fails again, before switching servers, record router time and `pidof xray`. Compare normal
resolution from a LAN client (`nslookup example.com <router-ip>`) with DoH probes from the router:

```sh
doh_probe() {
  url=$1; shift
  printf '\000\000\001\000\000\001\000\000\000\000\000\000\007example\003com\000\000\001\000\001' |
    curl --disable "$@" -fsS --connect-timeout 3 --max-time 6 \
      -H 'content-type: application/dns-message' --data-binary @- \
      -w '%{stderr}HTTP %{http_code}; %{time_total}s\n' "$url" | hexdump -C
}
for url in https://1.1.1.1/dns-query https://8.8.8.8/dns-query; do
  doh_probe "$url" --noproxy '*'
  doh_probe "$url" --noproxy '' --socks5-hostname 127.0.0.1:10808
done
```

Substitute the configured primary if different. A valid reply has HTTP 200, the DNS response bit,
RCODE 0 (low four bits of byte 3, zero-based), and a nonzero answer count (bytes 6–7).
The SOCKS probe follows split routing: only label it “via VPN” if Xray shows `socks-test -> proxy`
for the endpoint. Capture the results before restarting the service; a successful later probe
does not identify what failed on the previous VPN exit.

---

## 7. NanoPi R2S notes & troubleshooting

- **Performance.** The RK3328 has no AES hardware acceleration; realistic Reality/VLESS throughput
  is ~100–300 Mbit/s. If you're below that, it's the CPU, not a misconfig — tune XHTTP/sniffing,
  and prefer Reality over heavier TLS stacks.
- **Two NICs.** One R2S Ethernet port is behind USB3; make sure your LAN bridge (`br-lan`) is the
  one clients are on. The firewall intercepts `iifname "br-lan"` by default — if your LAN interface
  differs:
  ```sh
  # uci set monkey-business.global.lan_iface=<iface>
  # uci commit monkey-business          # without commit it reverts on reboot
  # /etc/init.d/monkey-business restart
  ```
- **A *Direct* entry looks ignored (e.g. `ping <IP>` from a LAN client times out).** `ping`/ICMP is
  not a valid test of your *Direct* list: only TCP/UDP is intercepted, and ICMP to a public IP is
  dropped by the kill-switch. Custom *Direct* entries live in Xray's routing only — there is no
  kernel bypass for them — so test with `curl`/`nc` (TCP), or add the host to *Direct* and confirm
  with **Dashboard → Check exit IP**, not with ping.
  The one exception is the **local region**: its CIDRs *are* in the kernel bypass sets
  (`mb_ru4`/`mb_ru6`, on whenever the split is `Bypass local` + `Russia`), which the leak-guard accepts — so
  those addresses do answer ping. A local-region IP that doesn't is simply missing from the set:
  ```sh
  # nft list set inet monkey_business mb_ru4 | head        # is the address in there?
  # sh /usr/share/monkey-business/ruset.sh build           # rebuild the sets from the CIDR list
  # sh /usr/share/monkey-business/ruset.sh status          # {"state":…,"v4":N,"v6":N}
  ```
  The sets are built at deploy time and **never refreshed automatically** (no cron, and *Update geo
  databases* only touches the `.dat` files) — rebuild them by hand once in a while. An empty set is
  not a leak: Xray's `geoip:<region> → direct` rule still sends that traffic direct, just slower.
- **`geo databases missing` on Turn on.** Do Section 3 first.
- **Stuck on "Starting…".** Xray crashed — `logread | grep xray`. Usual causes: wrong Reality
  params on the server entry, or a TPROXY port already in use.
- **Config survives reboot/sysupgrade.** `/etc/config/monkey-business` is UCI; keep it in your
  sysupgrade keep-list (it is by default) so servers and credentials persist.
- **`WARN: ubus object did not come up` right after deploy.** A `rpcd restart` can occasionally leave
  `ubusd` alive but not accepting connections (openwrt#9492) — rarer on hardware than in QEMU, but it
  *does* happen. `deploy-vm.sh` now detects an unreachable ubus and respawns `ubusd`+`rpcd`
  automatically; packet forwarding is unaffected (only management blips for a second). If you hit a
  wedge outside the script, recover with
  `killall rpcd ubusd; rm -f /var/run/ubus/ubus.sock; /sbin/ubusd & sleep 2; /sbin/rpcd &` — or just
  `reboot` (the boot itself is fine on hardware; only the QEMU dev-VM has the separate boot-hang).
- **`apk` vs `opkg`.** `deploy-vm.sh` installs runtime deps via whichever your build has. If neither is
  found, install `xray-core kmod-nft-tproxy rpcd-mod-ucode ucode-mod-uci ucode-mod-fs curl` by hand.
- **Direct (non-tunnelled) traffic is slow — seconds to first byte — while the tunnel itself is
  fine.** One known cause: if your ISP hands out no IPv6, `odhcp6c` on `wan6` keeps retrying, burns
  CPU and causes SYN retransmits on direct traffic. It looks like CGNAT or a monkey-business routing
  bug; it is neither. **Confirm before changing anything** — the process should be visibly spinning
  and the log full of retries:
  ```sh
  # top -b -n1 | grep odhcp6c        # noticeable CPU on a supposedly idle router
  # logread | grep -i odhcp6c | tail
  # ip -6 addr show dev $(uci -q get network.wan.device)   # no global IPv6 = nothing to wait for
  ```
  If that matches, disable WAN IPv6. This turns off IPv6 on the WAN entirely — fine when the ISP
  gives you none, but don't do it if you actually have working IPv6:
  ```sh
  # uci set network.wan6.disabled='1'
  # uci commit network
  # /etc/init.d/network restart
  ```
  Verified on one ISP/device; if the symptoms don't match the checks above, look elsewhere.
- **Out of space on the overlay.** A stock ImmortalWrt image leaves a small rootfs; xray-core plus the
  two `.dat` files fill it quickly. You can grow the SD card's ext4 partition from macOS — see
  [docs/sd-expand-macos.md](sd-expand-macos.md).

---

## 8. Shared VPN health and recovery

The procd `monkey-business-observer` service owns the sole HTTPS/UDP observer,
asynchronous availability jobs and recovery. Installation enables it and removes
the old cron watchdog entry. `watchdog.sh` remains a compatibility status command;
editing its old environment variables no longer configures recovery.

Rounds start every 15 seconds, finish within 12 seconds and use independent two-round
HTTPS/UDP confirmation. Unknown interrupts streaks, stale evidence is not a new
diagnosis, and UDP-only failure does not trigger general VPN recovery. Confirmed
HTTPS failure uses soft restart, hard restart, confirmed failover and full stop/start;
down retries back off from 60 to 600 seconds. Corporate fallback is independent of
this recovery ladder and respects its own return cooldown.

If the corporate policy snapshot is lost while HTTPS is healthy, recovery runs a
separate `policy` action: it re-applies the current server without probes or
reselection, at most once every 600 seconds, and does not reset the ladder. Until
then the dashboard's Routing panel shows a notice instead of the editor and returns
by itself once the snapshot is restored. **Repair now** in that notice runs the
same re-apply immediately; the VPN reconnects for a few seconds. If the current
server has since left the subscription, the re-apply fails; switching to any server
works without the snapshot and restores it.
`update-remote` refuses while recovery is active.

Routing Apply retains the actual outbound even if a subscription changed underneath
it. Boot reconciliation uses that private snapshot and committed routing. The runtime
requires cgroup v2/`cgroup.kill`, nft socket-cgroup and TPROXY modules, ucode socket/fs/uci,
curl with CA certificates, GNU timeout, flock and conntrack. A missing dependency
causes an explicit startup failure; an unsupported platform is not qualified by a
successful file copy.

See the [user guide](routing-availability.md), [local/security evidence and hardware
gate](routing-availability-acceptance.md). NanoPi installation and measurements require
separate authorization. Runtime status is in `/tmp/mb-runtime/health.json`,
`recovery.json` and `corporate.json`; do not copy private job definitions or applied
configurations into reports. Use the public RPC status instead.

## 9. The RTL8153B USB NIC: firmware & watchdog

On the R2S the entire LAN is `eth1` — an RTL8153B USB3 adapter on the `r8152` driver (the built-in
`eth0` serves WAN). OpenWrt ships firmware `rtl8153b-2 v2 (04/27/23)`, which **hangs the TX queue**
on this board ([openwrt#22130](https://github.com/openwrt/openwrt/issues/22130)): the log fills with
`NETDEV WATCHDOG: transmit queue 0 timed out`, packets are dropped, connections take seconds to
establish, and under load the controller goes into a USB reset and the LAN disappears entirely.
FriendlyELEC ships `v1 (10/23/19)`, which does not have the bug.

The deploy fixes this for you: `nicfw.sh apply` installs the v1 blob from the repo over the packaged
one and pins it in `/etc/sysupgrade.conf` so it survives `sysupgrade`. The step is idempotent and
guarded — on other hardware (no `r8152` driver) it does nothing at all.

**The firmware only takes effect after a reboot** — the driver reads it at probe time, and
re-binding the USB device during the deploy is not an option: the deploy travels over that same LAN.

```sh
# sh /usr/share/monkey-business/nicfw.sh status
{"driver_r8152":"yes","v1_installed":"yes","kept_on_sysupgrade":"yes"}
# reboot
# ethtool -i eth1 | grep firmware      # after the reboot: rtl8153b-2 v1 10/23/19
```

On top of that sits a safety net: `nicwatch.sh`, run from cron every minute (in case the firmware
was not applied, or v1 stalls too). A tick costs two sysfs reads and no network probes. It reacts
**only** to a genuine stall: `tx_errors` grew while `tx_packets` did not. Growing `tx_errors` alone
is not enough (the counter also rises from harmless errors) — otherwise the watchdog would drop a
perfectly live LAN itself. Escalation: first strike bounces the link, further strikes re-bind the
USB device; if the stall persists, attempts back off so the LAN isn't dropped every minute while
you're trying to fix it by hand.

```sh
# cat /tmp/mb-nicwatch/state         # tx_errors tx_packets strikes
# logread -e mb-nicwatch
```

---

## 10. Multiple subscriptions

**Servers → Subscriptions → + Add subscription** adds a second (third, …) provider: a sheet asks for
a name and the URL and fetches at once; a failed fetch leaves nothing behind. Each row edits *Name*,
*URL* (masked until focused) and *Auto-update* in place — the interval is in minutes, 10–120, `0`
turns it off (on a phone: a switch and a slider). *Fetch* and *Ping* act on that subscription; the
trash button deletes it together with its servers after a confirmation (manual servers stay; deleting
the active one makes the next one active). Edits are staged until *Save & Apply*; a changed URL is
re-fetched then. *Fetch*, *+ Add subscription* and the *HWID* switch commit pending edits first (*Reset* no longer undoes
them) and block the page until the download ends. An existing single-subscription config keeps
working as is — no migration.

- **One subscription is active, the others are a reserve.** Candidates go in this order: servers of
  the active subscription plus your manual servers (drag order), then the other subscriptions, in
  their order. Failover may walk into the reserve on its own without changing the active one; the
  next apply starts from the active one again. The active subscription changes by itself only when it
  dies (below); switching back is manual.
- **Switching:** with two or more subscriptions, **Dashboard → Status** shows a *Subscription*
  selector. A choice is applied at once (with the VPN off it is only saved) and rolled back if the
  apply fails. *now via reserve: B* means traffic currently goes through a reserve subscription.
- **A dead subscription** (expired, or out of traffic per the provider's userinfo) is marked in the
  selector and skipped as a reserve. If the **active** one dies, the next alive subscription becomes
  active within a minute, and the Dashboard shows *Switched automatically: A expired.* Picking a dead
  subscription by hand is refused while an alive one exists — refresh it first (*Fetch*), then pick.
- **The traffic bar** shows the subscription the tunnel goes through.
- **Ping:** *Test latency* (all), *Ping* per subscription group and per server row on the Dashboard,
  *Ping* per subscription row on Servers. The Servers table has its own *Ping* column
  (last results, refreshed by a subscription's *Ping* and *Ping all* above the table); *Sort by ping* moves the
  fastest rows to the top, unreachable and unmeasured ones to the bottom — the row order is the connect
  priority, so it takes effect on *Save & Apply*. A server slower than 1 s or unreachable is
  marked *auto-off* and skipped when connecting until a later ping succeeds (the results live in
  RAM). hysteria2 (UDP) cannot be TCP-pinged and shows *n/a*. The **Off** column in the Servers
  table excludes a server for good; it is still listed and pinged.
- **Device ID (HWID).** Some providers (Remnawave with a device limit) return real servers only to
  clients that send a device ID; without it they answer with placeholder servers or `404`. Each
  subscription row has a *HWID* switch (on a phone: *Send device ID (HWID)*). It starts off and turns
  on by itself the first time the provider asks for the ID; the fetch is then repeated once with it.
  Switched off by hand, it stays off. The ID comes from the router's hardware (device-tree serial,
  DMI, factory MAC) and is hashed, so the raw serial never leaves the router. Each new ID takes one
  device slot of the subscription. A placeholder answer never replaces the server list: the fetch
  fails with a message (*device limit*, *rejected*, *requires the device ID*) and the old servers
  stay. Every fetch sends `User-Agent: monkey-business/<version>`, with or without the ID.
- **Owner device profile.** Some providers refuse the router's own ID and sell router access as a
  separate service (*rejected*). The gear next to *HWID* (shown while *HWID* is on) opens *Device ID for
  the provider*. In *Owner device* mode the router sends the headers your Happ app sends from your phone or
  computer instead of its own ID. **This works around the provider's terms**: the provider may notice it
  (a different TLS fingerprint, one device seen from two IP addresses when you are away from home) and
  block the subscription. The mode stays locked until you tick *I understand the risk of the
  subscription being blocked*. If the router has already sent its own ID, remove that device in the
  provider's account. Two ways to get the profile:
  - *Capture from the device*: the router shows a QR code and a one-time link
    `http://<router LAN IP>:8099/mb-capture/<token>`, valid for 10 minutes. In Happ on the same LAN tap
    *+*, add a subscription from the QR code or the clipboard, wait for the *✅ Data received* node, then
    delete that subscription in Happ. Happ must send its HWID; without it the router asks you to turn it
    on and keeps waiting. The link is served by a separate uhttpd instance on port 8099
    (`uhttpd.mb_capture`) that answers private addresses only and needs `uhttpd-mod-ucode`. `make
    deploy` and `make update` install a module build that matches the installed uhttpd; on a
    mismatch they leave capture off and print the command to bring both to one build: `apk update &&
    apk add -u uhttpd uhttpd-mod-ubus uhttpd-mod-ucode`, then repeat `make update`. Without the
    module the sheet says capture is unavailable and only manual entry works. A phone on a guest
    Wi-Fi with client isolation cannot reach the link either.
  - *Enter manually*: header name and value rows; `x-hwid` is required, transport headers (`host`,
    `cookie`, `accept-encoding` and similar) are not allowed.

  If the provider rejects the router's ID already when you add the subscription, the add sheet offers
  *Add via owner device*: the subscription is saved without servers and this setup opens right away.
  Automatic switching never picks a subscription without servers.

  *Save and verify* stores the profile, switches the mode and fetches the subscription. If the provider
  still answers with placeholders, the fetch fails with *rejected*, the server list stays and there is
  no fallback to the router's ID. The fetch sends exactly the profile's headers and follows redirects
  only within the same host: a redirect to another host fails without sending the profile there.
  Switching back to *Router* keeps the profile. The profile lives in
  `/etc/monkey-business/owner/<section>.json` (mode 0600), not in UCI. **sysupgrade does not keep it**:
  `/etc/monkey-business/` is not in the keep-list, while the UCI mode is, so after a sysupgrade every
  fetch fails with *The owner device profile is missing or damaged* until you capture it again. To keep
  it, add `/etc/monkey-business/owner/` to `/etc/sysupgrade.conf`; configuration backups then contain
  your phone's HWID. Changing the subscription URL does not reset the profile: delete it before pointing
  the subscription at another provider, or that provider receives your phone's headers.

### Manual check on the router

Run after deploying a change that touches subscriptions. `<A>` is the active subscription's section
id, `<B>` the other one (`uci show monkey-business | grep =subscription`). Turn the VPN on first.

0. **Fresh UI.** Open Servers with a plain reload, no cache clearing. Expect: Servers shows the
   *Subscriptions* panel — one row per subscription with *Fetch*, *Ping* and a trash button, and
   *+ Add subscription* in its header — and the table has *Subscription* and *Off* columns. A form
   with *Fetch subscription* buttons means the browser served the old scripts from its cache: the deploy must touch
   `/lib/apk/db/installed`, whose mtime is part of the `?v=` of every LuCI script.

1. **Two subscriptions.** Add B and *Fetch*. Expect: the Dashboard shows the *Subscription* selector,
   the server table is grouped into *Active: A* and *Reserve: B*.
2. **Switching.** Pick B on the Dashboard. Expect: the page reloads connected, and

   ```sh
   # ubus call monkey-business status | grep -E '"(active_sub|sub|reserve)"'   # active_sub = <B>
   # cat /etc/monkey-business/active                                            # <B>/<tag>
   ```

   A manual server placed above B's servers is picked first: then `active` holds a bare `<tag>` and
   `sub` is null. Run this check with manual servers below or turned *Off*. Pick A again before the
   next steps.
3. **Automatic switch.** Make A expired and stop its refresh (a fetch would restore the real expiry):

   ```sh
   # uci set monkey-business.<A>.auto_update=0
   # uci set monkey-business.<A>.expire=1
   # uci commit monkey-business
   # sh /usr/share/monkey-business/subupdate.sh      # or wait for the next cron minute
   # logread -e mb-subupdate | tail -n 3
   # uci get monkey-business.global.active_sub       # <B>
   # cat /tmp/mb-runtime/autoswitch.json                           # JSON: from/reason
   ```

   Expect the log line `подписка <A> expired: активной стала <B>`, the Dashboard banner
   *Switched automatically: A expired.*, and the selector showing B with A marked dead. Out of traffic
   works the same way — `uci set monkey-business.<A>.total=1` and
   `uci set monkey-business.<A>.used_download=1` instead of `expire`; the banner then says *ran out of
   traffic*.
4. **No repeated writes.** Run `subupdate.sh` again: no new `mb-subupdate` line, and
   `date -r /etc/config/monkey-business` does not change.
5. **Dead pick refused.** Pick A on the Dashboard. Expect the warning *Subscription not switched:
   subscription is expired: update it or pick an alive one*; the selector returns to B.
6. **Restore A.**

   ```sh
   # uci set monkey-business.<A>.expire=''
   # uci set monkey-business.<A>.total=''
   # uci set monkey-business.<A>.used_download=''
   # uci set monkey-business.<A>.auto_update=1
   # uci commit monkey-business
   ```

   *Fetch* A on Servers, pick A on the Dashboard. Expect the banner to disappear
   (`/tmp/mb-runtime/autoswitch.json` is gone).
7. **Subscription-switch serialization.** Hold the subscription worker's lock, then expire A as in step 3:

   ```sh
   # flock /tmp/mb-runtime/subupdate-switch.lock sleep 60 &          # without flock: mkdir /tmp/mb-runtime/subupdate-switch.lock.d
   # uci set monkey-business.<A>.auto_update=0
   # uci set monkey-business.<A>.expire=1
   # uci commit monkey-business
   # sh /usr/share/monkey-business/subupdate.sh
   # logread -e mb-subupdate | tail -n 1
   ```

   Expect, after about 30 s, `автопереключение подписки отложено: watchdog занят` and `active_sub`
   still `<A>`. Release the lock (wait for `sleep`, or `rmdir /tmp/mb-runtime/subupdate-switch.lock.d`) and run
   `subupdate.sh` again — now it switches to B. Restore A as in step 6.
   The log wording above is historical; the active observer does not use this lock.
8. **Availability and Off.** Availability buttons start asynchronous HTTPS/UDP checks,
   including Hysteria and disabled nodes. A failure never changes manual Off. Results show
   independent UDP state, age and base latency. Sort prepares a draft within group positions;
   **Apply priority** saves it for the next connection and leaves the running VPN intact.
   Node field edits use their regular configuration flow. See the
   [user guide](routing-availability.md) for freshness and cancellation rules.
9. **Device ID (HWID).** Only on the router itself: every new device ID takes a slot of the
   subscription. Pick a subscription whose provider limits devices and put it in auto mode:
   `uci -q get monkey-business.<A>.send_hwid` prints nothing; if it prints a value, run
   `uci -q delete monkey-business.<A>.send_hwid && uci commit monkey-business`. Run *Fetch*.
   Expect: servers are fetched and the switch is on
   (`uci get monkey-business.<A>.send_hwid` → `1`), or a *rejected* / *device limit* message with
   the server list unchanged. A *placeholder servers* message means the provider does not mark its
   placeholders as HWID ones, so auto mode cannot tell what it wants: turn *HWID* on by hand. Switch *HWID* off and run *Fetch*: expect *requires the device ID*,
   the list unchanged and `send_hwid` → `0`. Switch it back on.
10. **Owner device profile.** Needs Happ on a phone in the router's LAN; accepting the risk can get the
    subscription blocked. On the router: `ls /usr/lib/uhttpd_ucode.so` prints the path and
    `uci -q get uhttpd.mb_capture.ucode_prefix` prints `/mb-capture=…`; LuCI keeps working. With *HWID*
    on, the gear opens *Device ID for the provider*; *Router* lists the router's headers, `x-hwid`
    masked. *Owner device*: everything below the warning is disabled until the risk box is ticked.
    *Capture from the device* shows a QR code, a `http://<LAN IP>:8099/mb-capture/…` link and a 10:00
    countdown. Add it in Happ with HWID sending off first: Happ shows the *⚠️* node and the sheet asks to
    turn HWID on. Turn it on and refresh the subscription in Happ: Happ shows *✅ Data received*, the
    sheet lists the captured headers. *Save and verify*: expect *Profile saved and verified: N servers
    received* with real servers, the gear in the warning colour,
    `uci get monkey-business.<A>.hwid_identity` → `owner`, `ls -l /etc/monkey-business/owner/` → `-rw-------`,
    and `logread | grep -c mb-capture` → `0`. *Edit* → *Save and verify* keeps *Captured from the device*
    with the same date. Move the profile file out of `/etc/monkey-business/owner/` and reload the page: the
    row hint reads *Nothing is sent: the owner device profile is missing*, the sheet header *Now sent:
    nothing, the profile is missing*; move the file back. Delete the capture subscription in Happ.
    *Router* switches back and *Fetch* uses the router's ID again.
