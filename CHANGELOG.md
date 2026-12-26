# Changelog

[Русский](CHANGELOG.ru.md)

## 1.0.0 — 2026-12-26

- Send the router's hashed hardware ID (HWID) with a subscription fetch when the provider asks for it, with a per-subscription switch. Placeholder answers no longer replace the server list. Every fetch identifies itself as `monkey-business/<version>`.
- Add an opt-in owner device profile per subscription: the router sends the headers Happ sends from the owner's phone instead of its own HWID, captured through a one-time LAN link with a QR code (`uhttpd.mb_capture` on port 8099, needs `uhttpd-mod-ucode`, installed by `make deploy` and `make update` when its build matches the installed uhttpd) or entered by hand. This works around provider terms and can get the subscription blocked, so it stays locked until the risk is acknowledged. The profile lives in `/etc/monkey-business/owner/` and is not kept by sysupgrade.
- When the provider rejects the router's HWID while adding a subscription, *Add via owner device* keeps the subscription without servers and opens the owner device setup. Automatic switching skips subscriptions without servers and no longer reports a switch from a deleted subscription.
- Parse xray-JSON subscriptions (the format Remnawave serves to Happ): VLESS and Hysteria 2 outbounds become servers, duplicates of the auto-select config are dropped, and outbounds the router cannot reproduce are reported instead of added.
- Add an opt-in Direct DNS backup and keep scoped direct DNS running during VPN recovery and automatic stops.
- Allow exact DNS names in Corporate tunnels and refresh their IPv4 routes automatically.
- Add an explicit Direct, bypass VPN mode for RDP and other destination-specific exceptions.
- Keep the editor open with actionable errors until Done successfully updates the routing draft.
- Add an opt-in daily SD incident journal with 30 local dates, 512 KiB per date and a 16 MiB total limit. Pause writes and cleanup when the clock is unconfirmed; exclude connection and DNS query names.
- Fix corporate tunnel controls on narrow cards and clarify manual switch outcomes in English and Russian.
- Add an opt-in Google DoH backup through the VPN and fix an indefinite wait in the health observer.
- Separate initial `make deploy` from live `make update`; validate and roll back updates without restarting the VPN or network. Require `dig` only for corporate hostname rules.
- Refresh LuCI’s resource URL version after a successful UI update so a normal browser reload picks up the new files.

## 0.2.0 — 2026-11-02

- Add LAN-only corporate IPv4/port routing with independent HTTPS/UDP fallback,
  exact-port precedence, return cooldown and precise connection resets.
- Retain the actual applied VPN outbound during scoped routing changes; add
  revisioned routing, server-order and diagnostic-settings Apply operations.
- Add asynchronous HTTPS/STUN availability jobs, typed server references,
  bounded completed-result caching and group-preserving manual ranking.
- Replace cron VPN monitoring with one procd health observer and fenced recovery;
  isolate diagnostics with authenticated listeners, cgroup v2 and nft socket guards.
- Restrict read-only RPC access, retire executable watchdog state and harden
  downloads, temporary files, process cleanup and device deployment.
- Include the compact Dashboard/Servers/Settings UI and multi-subscription work
  previously developed on the local development branch.
- Migrate ping consumers to API v2 and document the required page reload,
  dependencies, EN/RU user flows, security verification and rollback preparation.

This is a source release. The OpenWrt SDK package target remains unimplemented.
Physical 50-node resource limits, controlled LAN/flow-offload, cold boot and complete
installed LuCI acceptance remain open. See [security verification](docs/security-audit.md)
and the [acceptance procedure](docs/routing-availability-acceptance.md).
