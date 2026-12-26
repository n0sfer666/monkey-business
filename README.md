# monkey-business

**English** | [Русский](README.ru.md)

A minimalist VPN client for **OpenWrt / ImmortalWrt** routers (target hardware: **NanoPi R2S**).
Reality + VLESS + XHTTP (and hysteria2) with a simple LuCI interface — a lightweight alternative to
passwall / v2rayA.

Source release **1.0.0**: [changes](CHANGELOG.md),
[security verification and known limits](docs/security-audit.md).

```
LuCI (JS) → rpcd (ucode) → UCI → config generator → Xray-core + nftables TPROXY + dnsmasq
```

Subscription import (auto-detected format) or manual `vless://` / `hysteria2://` servers; split
routing by geoip/geosite (local region direct, the rest through the tunnel), kill-switch, IPv6-leak
block, DoH split-DNS, anti-DPI (uTLS + XHTTP padding), and a one-screen dashboard.

Both protocols live in **one** server list: the protocol is a property of the server, so list order
stays the single priority and failover crosses protocols. hysteria2 runs as a separate client next
to Xray (its `proxy` outbound becomes a local socks) — the split, DNS and kill-switch rules are
exactly the ones VLESS uses. The client binary is installed with a button on the dashboard.

Two things happen without you asking. **Local-region traffic skips the proxy in the kernel**: its
CIDRs live in nftables sets (`mb_ru4`/`mb_ru6`) that are excluded from TPROXY, so it never pays the
Xray hop — the `geoip:<region> → direct` rule inside Xray stays as a safety net. And **a dead tunnel
heals itself**: one procd observer checks HTTPS and UDP independently every 15 seconds and climbs a ladder — *soft bounce →
hard restart → fail over to the next working server → full stop/start → fall back to direct* —
rather than leaving the LAN behind a fail-closed kill-switch. The same kind of probe picks the server when you connect: candidates are tried in list
order and the first one that actually carries traffic wins.

> ⚠️ **Work in progress.** The backend (subscription parser, config generator, rpcd handlers) is
> covered by host unit tests; the network path (TPROXY/DNS) by a netns harness and real-`xray`
> config validation. Physical 50-node resource limits, LAN/flow-offload and cold-boot
> acceptance remain open; see the [security report](docs/security-audit.md).

---

## Install

The app runs on the router. Two ways to get it there.

### From scratch on a Mac

No programming needed: copy each command into **Terminal** (Applications → Utilities), press
Enter, and wait for it to finish before the next one.

1. Install Apple's command-line tools (a window opens, press **Install**):

   ```sh
   xcode-select --install
   ```

2. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and start it once
   (the whale icon appears in the menu bar).

3. Download the project and enter its folder:

   ```sh
   git clone https://github.com/n0sfer666/monkey-business.git
   cd monkey-business
   ```

4. Prepare everything and connect to the router (it asks for the router's `root` password once;
   the characters are not shown while typing):

   ```sh
   make setup HOST=root@192.168.1.1
   ```

5. Copy and run the command `make setup` prints at the end: `make deploy HOST=…` for a new
   router or `make update HOST=…` when Monkey Business is already installed.

If something fails, the message says what to copy and run next. The first run downloads
Docker images and takes a few minutes; later runs are fast.

### Option A — deploy over SSH (no packaging)

For a **first installation** on OpenWrt/ImmortalWrt, run:

```sh
make setup HOST=root@<router-ip>           # once: Docker images, JS deps, SSH key on the router
make deploy HOST=root@<router-ip>
```

For an **existing installation**, run:

```sh
make update HOST=root@<router-ip>
```

Update runs the local release checks, preserves the live VPN and settings, and
rolls back on failure. To explicitly turn on SD incident logging, add `DIAGNOSTICS=1`.

`<router-ip>` is your router's LAN address — usually `192.168.1.1` (the private `192.168.x.x` range).

This installs the rpcd plugin, LuCI views, init script, firewall and geo scripts, and idempotently
pulls the runtime deps (`xray-core`, `kmod-nft-tproxy`, `curl`, the rpcd/ucode mods) via `apk`.
Then open LuCI → **Services → monkey-business VPN**.

A step-by-step walkthrough for the NanoPi R2S (deps, geo databases, first connection, verification)
is in **[docs/install-nanopi.md](docs/install-nanopi.md)**.

### Option B — SDK packaging (not implemented)

`make package` is a placeholder and exits with an explanation. This release does
not produce an `.ipk` or `.apk` artifact. Use Option A to install the source layout;
SDK feed integration remains future work (see `scripts/package.sh`).

### First run

1. **Servers** tab — paste your subscription URL and *Fetch*, or add a `vless://` / `hysteria2://`
   server manually.
   A second provider is another *Add subscription*; the active one is switched on the Dashboard
   ([multiple subscriptions](docs/install-nanopi.md#10-multiple-subscriptions)).
2. **Dashboard** — *Update geo databases* (downloads & validates geoip/geosite `.dat`).
3. **Dashboard** — *Install / update hysteria* — only if your list contains hysteria2 servers.
4. **Dashboard** — *Turn on*. *Check exit IP* confirms traffic leaves through the tunnel.

### Optional Direct DNS backup

In **Settings → DNS**, set **Direct DNS backup** to opt in (Xray 26.10.31 or newer).
Use different literal IPv4 DNS servers on port 53 for the primary and backup. Both
must answer the same private zones if you use them. Leaving the backup blank keeps
the existing DNS behavior.

In Split mode the backup serves only the existing direct DNS scope, including
private domains; in All over DoH mode it serves only the VPN server's exact
bootstrap hostname. The backup is tried after the primary returns no address or
hits its 800 ms timeout. Tunnel-only names never use these resolvers. The independent
resolver stays up during VPN restarts and automatic stops. If it cannot start at
boot, only intercepted DNS is blocked until recovery or **Turn off**. Explicitly
turning off the VPN removes DNS interception. Other VPN failover rules stay unchanged.

---

## Development

Code is edited on the host; checks run in a Linux container (built automatically on first use),
because a macOS host has no ucode/nftables/netns.

```sh
make test        # lint (shellcheck + ucode syntax + eslint) + ucode unit/snapshot tests
make test-integ  # netns TPROXY interception + generated config validated against a real xray
```

Layout:

| Path | What |
|------|------|
| `src/parser/` | subscription parser (base64 / uri-list; auto-detect; `vless://` + `hysteria2://`) |
| `src/generator/` | UCI → Xray JSON generator (abstracted for a future sing-box backend) + the hysteria client config |
| `src/rpcd/` | pure rpcd handlers (host-tested; ubus/uci bound in `root/…/rpcd/ucode`) |
| `src/runtime/` | device-bound helpers pulled out of the rpcd plugin (hysteria config/install/probe) |
| `src/lib/` | shared utils (URI parsing) |
| `luci/` | LuCI client-side JS views (dashboard / servers / settings) + the split panel (`routing.js`, rendered inside the dashboard) + menu + ACL |
| `root/` | on-device files: UCI default, procd init, runtime rpcd plugin |
| `root/usr/share/monkey-business/` | on-device shell: `observer-daemon.uc` + `recovery-daemon.uc` + `availability-daemon.uc` (shared health, recovery and async jobs; old watchdog is a compatibility status command), `ruset.sh` (nft direct-bypass sets), `geo.sh`, `fetch.sh` (shared downloader: socks fallback, stalled mirrors dropped by a speed floor), `boothealth.sh`, `hysteria.sh` + `hysum.sh` (hysteria2 client installer, checksum confirmed by a majority of mirrors), `subupdate.sh` (scheduled subscription refresh), `nicfw.sh` + `nicwatch.sh` (RTL8153B USB NIC, see [install guide §9](docs/install-nanopi.md#9-the-rtl8153b-usb-nic-firmware--watchdog)) |
| `scripts/firewall/` | nftables TPROXY apply/flush |
| `scripts/expand-sd.sh` | grow the SD card's ext4 partition from macOS ([docs](docs/sd-expand-macos.md)) |
| `test/` | ucode harness + unit/snapshot tests + netns integration |

Pure logic (`parser`, `generator`) stays free of `uci`/`ubus` so it is host-testable; the only
device-bound code is the runtime rpcd plugin and the shell scripts. See `.context/` for the full
architecture, conventions, and specs.

### Preview on a live router (dev VM)

See the app on a real ImmortalWrt aarch64 system in QEMU before flashing hardware:

```sh
make dev            # boot the VM, provision it, deploy the app, add the subscription
make dev FIXTURE=1  # same, plus seeded UI variants (second subscription, off / manual / unreachable / hysteria2 server)
make dev-test-split # check split routing: exit IP/country via the SOCKS test inbound
make dev-down       # stop the VM and reset it (the downloaded image and geo databases stay cached)
```

Then open **http://localhost:8090** (login `root` / `root`) → **Services → monkey-business VPN**.
Override the port with `MB_VM_HTTP_PORT=NNNN make dev` if 8090 is taken
(nushell: `with-env { MB_VM_HTTP_PORT: "NNNN" } { make dev }`).

`make dev` is idempotent: each step runs only when needed.

- **VM** boots unless already running. The first run downloads the image to `.dev-vm/cache/`.
- **Provision** (static IP 10.0.2.15, root password, LuCI) runs unless SSH `root`/`root` works and `uhttpd` exists.
- **Geo** databases come from the host cache `.dev-vm/cache/geo/` (`scripts/dev-geo.sh`), so the VM
  does not download them while the cache is complete (otherwise deploy downloads the missing ones in
  the VM). An empty cache is filled from the router (`root@192.168.1.1`, override:
  `MB_GEO_R2S`). On every run the cache is checked against the `.sha256sum` files on the mirrors of
  `geo.sh` and re-downloaded only on mismatch; without network the cache is used as is. A file is
  copied into the VM only when its sha256 differs.
- **Deploy** runs when the hash of `luci/`, `root/`, `src/`, `scripts/` differs from the one stored in
  the VM (`/etc/mb-dev-deployed`), so re-running `make dev` after a code change redeploys. The hash is
  stored only after the `monkey-business` ubus object shows up.
- **Dev flag** `monkey-business.global.dev=1` is set before the deploy restarts rpcd and cron on an
  existing config, and right after the first deploy on a fresh VM, so before any subscription. The stand
  never sends the device ID (HWID): a provider that requires it fails the fetch with *the test stand
  never sends it*, and no device slot is taken.
- **Subscription** is added from `.context/notes/vpnon-sub.local` (override: `MB_VM_SUB_FILE`) if the
  file exists and the VM has none. The URL goes over stdin, never into
  a command line, and is never printed.
- **Fixture** (`FIXTURE=1`) serves `scripts/fixture/sub.txt` from the host over HTTPS (with
  `subscription-userinfo`): subscriptions accept `https://` only. The certificate comes from a stand-only
  test CA (`scripts/fixture/tls.sh`, kept in `.dev-vm/fixture-tls`, reissued after `make dev-down`),
  trusted only inside the VM. The stand adds it as the *Fixture* subscription (auto-update off), turns one
  server off and adds a manual server (`scripts/fixture/seed.uc`). The unreachable server points at
  `127.0.0.1:9` inside the VM, so it fails regardless of the host network. Re-running re-fetches the
  fixture and adds nothing twice.
  The fixture appends the headers of every request to `.dev-vm/fixture-tls/headers.log` (one JSON
  array per line), so an owner device profile fetch can be checked header by header.

| Command | Purpose |
|---------|---------|
| `make dev` | bring the test stand up in one command (VM, provision, geo, deploy, subscription) |
| `make dev FIXTURE=1` | the same plus seeded UI variants for mockup checks |
| `make dev-ssh` | SSH into the VM (`root` / `root`) |
| `make dev-console` | attach to the VM serial console |
| `make dev-status` | VM status |
| `make dev-down` | stop the VM and reset it; the next `make dev` starts from a clean disk |

> The VM uses QEMU user-mode NAT (SSH `:2222→22`, LuCI `:8090→80`) — enough for UI/logic work.
> The "LAN client through TPROXY" scenario is exercised by `make test-integ`, not this VM.

---

## Troubleshooting

### Dev VM (QEMU)

On Apple Silicon the VM uses **HVF** (near-native); elsewhere it falls back to slow TCG emulation.

- **Boot hangs at `procd: - ubus -` (SSH "banner exchange" timeout) — on reboot OR on a second
  boot of an already-used disk.**
  A QEMU-emulation race where `ubusd` doesn't come up on any *non-first* boot
  (openwrt/openwrt#9492, #13600) — **not** the app, and not fixed by HVF/virtio-rng. Only the first
  boot of a fresh disk is reliable. `make dev-down` resets the disk, so `make dev` always boots a
  fresh one. If `make dev` stops with a boot timeout, reset and start over (~5–8 min):
  ```sh
  make dev-down
  make dev
  ```
  Never `reboot` the guest — use `make dev-down` / `make dev`. This race does not occur on real
  NanoPi R2S hardware.

- **The ubus object doesn't register / `Failed to connect to ubus` after the deploy step of `make dev`.**
  Handled by the current scripts; if you hit it, two things were historically at play:
  1. **rpcd compiles ucode plugins from a buffer** (no file path), so the rpcd entrypoint must use
     an **absolute** import path. Relative `./…` imports fail under rpcd (but work via the `ucode`
     CLI, which hides the bug). Transitively imported `lib/` modules may stay relative.
  2. **Emulated `ubusd` wedges on `rpcd restart`** (alive but stops accepting connections,
     openwrt#9492). `make dev` detects this and **respawns `ubusd`+`rpcd` fresh** (dev VM only,
     via `MB_UBUS_RESPAWN=1`; never on real hardware).
  Also, macOS `tar` adds AppleDouble `._*` files — the deploy strips them (`COPYFILE_DISABLE=1`);
  they would otherwise reach a real R2S too. Verify on the target:
  `cat /usr/share/rpcd/ucode/monkey-business.uc | ucode -R -` (must exit cleanly), then
  `ubus call monkey-business status`.

- **No internet in the VM / `apk` fails / LuCI didn't install.** The guest must be on `10.0.2.15`
  (QEMU SLIRP). Provision in `make dev` sets this statically; verify with `make dev-ssh` then
  `ip -4 addr show br-lan`. If it shows `192.168.1.1`, run `make dev-down`, then `make dev`.

For the backend (ubus/rpcd/ucode/xray) the most reliable target is real hardware — `deploy-vm.sh`
can target a NanoPi R2S over SSH (see Install → Option A).

### Runtime (on the router)

- **`Turn on` fails / `geo databases missing`.** Xray won't start without geoip/geosite `.dat`.
  Press **Update geo databases** on the Dashboard first (downloads ~30 MB in the background and
  validates with `xray -test` before installing — slower than the ubus timeout, hence the button).
- **`no servers — add a subscription or a manual server first`.** Import a subscription on the
  Servers tab, or add a `vless://` server manually.
- **Apply fails with an Xray message.** The generated config is validated with `xray -test` before
  being written; the first error line is surfaced. A common cause is a wrong Reality
  SNI/publicKey/shortId from the server entry.
- **Status stuck on "Starting…".** Xray started but isn't running — it likely crashed. Check
  `logread | grep xray`. (Liveness uses `pidof xray`; BusyBox `pgrep -x` does not match.)
- **"Check exit IP" returns an error.** The probe goes through the SOCKS test inbound — make sure
  the VPN is on and the service is running.
- **Settings/routing changes don't apply from LuCI.** Save & Apply commits server-side
  (`config_apply` / `set_routing`) so nothing is left in LuCI's "Unsaved Changes" limbo.
- **A LAN client can ping local-region IPs but not foreign ones.** Expected, with the kill-switch on
  (the default). ICMP is never proxied (only TCP/UDP is intercepted), so a foreign IP is dropped by
  the kill-switch, while a local-region IP is accepted because it sits in the `mb_ru4`/`mb_ru6`
  bypass sets. Ping therefore tells you set membership, not tunnel health — check with
  `nft list set inet monkey_business mb_ru4`.
- **The bypass sets are empty / local traffic still goes through Xray.** The CIDR list is built at
  deploy time; rebuild it by hand with `sh /usr/share/monkey-business/ruset.sh build` (there is no
  cron job and *Update geo databases* does **not** rebuild it — it only refreshes the `.dat` files).
  An empty set is not a leak: Xray's `geoip:<region> → direct` rule still routes that traffic
  directly, just more slowly. The mechanism has no switch of its own — it follows the split you
  picked on the Dashboard and is on only for **Bypass local + Russia** (the sets are filled from a
  RU CIDR list, so any other mode or region would send traffic around the tunnel you asked for).
  Pick another routing mode to turn it off; the Dashboard spells out what each choice enables.
- **The tunnel died and the router switched servers on its own.** The shared observer confirmed
  HTTPS failure and recovery selected a confirmed candidate. Dashboard shows active VPN health;
  recovery state is in `/tmp/mb-runtime/recovery.json`. See
  [the install guide](docs/install-nanopi.md#8-shared-vpn-health-and-recovery) for the escalation ladder.
- **Direct (non-tunnelled) sites are slow while the tunnel itself is fine.** Usually `odhcp6c`
  busy-looping on `wan6` when the ISP hands out no IPv6 — see
  [the install guide](docs/install-nanopi.md#7-nanopi-r2s-notes--troubleshooting).

---

## Feedback

Found a bug, hit a routing edge case, or want a feature? Please use GitHub:

- **Bugs / feature requests** → [open an issue](https://github.com/n0sfer666/monkey-business/issues).
  Include your router model, ImmortalWrt/OpenWrt version, the routing mode and local region, and the
  relevant `logread | grep -iE 'xray|monkey-business'` output (redact your subscription token/UUIDs).
- **Questions / ideas** → [GitHub Discussions](https://github.com/n0sfer666/monkey-business/discussions).
- **Patches** → pull requests welcome. Run `make test` (and `make test-integ` if you touched the
  generator or firewall) before submitting; keep commits in [Conventional Commits](https://www.conventionalcommits.org) style.

---

## License

[GPL-3.0](LICENSE).

Corporate routing and availability: [user guide](docs/routing-availability.md), [local qualification and open NanoPi acceptance](docs/routing-availability-acceptance.md).
