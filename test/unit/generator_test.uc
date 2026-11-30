import { test, assert, assertEq, assertThrows, run } from "../harness.uc";
import { parse } from "../../src/parser/subscription.uc";
import { generate, generateProbe, generateDirectDns } from "../../src/generator/xray.uc";
import { buildRouting } from "../../src/generator/routing.uc";
import { buildStreamSettings } from "../../src/generator/outbounds.uc";
import { buildDns } from "../../src/generator/dns.uc";
import { validateDohBackup } from "../../src/generator/doh-backup.uc";
import { validateDnsProfile } from "../../src/generator/direct-dns.uc";
import { readfile } from "fs";

const SERVERS = parse(readfile("test/fixtures/sub_urilist.txt")).servers;
const SERVER_A = SERVERS[0];
const SERVER_B = SERVERS[1];

function cfg(global, server) {
	return { global: global, server: server };
}

test("bypass-ru matches golden snapshot", function() {
	let golden = json(readfile("test/fixtures/xray_bypass_ru.json"));
	let out = generate(cfg(
		{ tproxy_port: 12345, routing_mode: "bypass-local", local_region: "ru", log_level: "warning",
		  ipv6_block: "0" },
		SERVER_A));
	assertEq(out, golden);
});

test("inbound is tproxy dokodemo-door", function() {
	let out = generate(cfg({ tproxy_port: 99 }, SERVER_A));
	assertEq(out.inbounds[0].protocol, "dokodemo-door");
	assertEq(out.inbounds[0].port, 99);
	assertEq(out.inbounds[0].streamSettings.sockopt.tproxy, "tproxy");
});

test("reality + xhttp stream settings", function() {
	let ss = buildStreamSettings(SERVER_A);
	assertEq(ss.network, "xhttp");
	assertEq(ss.security, "reality");
	assertEq(ss.realitySettings.publicKey, "PUBKEYA");
	assertEq(ss.xhttpSettings.mode, "auto");
});

test("ws + tls stream settings (server B)", function() {
	let ss = buildStreamSettings(SERVER_B);
	assertEq(ss.network, "ws");
	assertEq(ss.security, "tls");
	assertEq(ss.wsSettings.headers.Host, "b.example.com");
	assert(ss.realitySettings == null, "no reality for tls");
});

test("flow omitted when empty", function() {
	let out = generate(cfg({}, SERVER_B));
	let user = out.outbounds[0].settings.vnext[0].users[0];
	assert(!exists(user, "flow"), "no flow key when empty");
});

test("routing mode: global", function() {
	let r = buildRouting({ routing_mode: "global", ipv6_block: "0" });
	assertEq(r.rules[0].ip, ["geoip:private"]);
	assertEq(r.rules[length(r.rules) - 1].outboundTag, "proxy");
});

test("routing mode: gfwlist cn proxies the gfw list", function() {
	let r = buildRouting({ routing_mode: "gfwlist", local_region: "cn", ipv6_block: "0" });
	assertEq(r.rules[length(r.rules) - 1].outboundTag, "direct");
	assertEq(r.rules[1].domain, ["geosite:gfw"]);
});

test("routing mode: gfwlist ru/ir has no blocked list, only custom proxy", function() {
	for (let region in ["ru", "ir"]) {
		let r = buildRouting({ routing_mode: "gfwlist", local_region: region, ipv6_block: "0", custom_proxy: "x.com" });
		assertEq(r.rules[0], { type: "field", domain: ["x.com"], outboundTag: "proxy", inboundTag: ["tproxy-in", "socks-test"] });
		for (let rule in r.rules)
			if (exists(rule, "domain"))
				for (let v in rule.domain)
					assert(index(v, "geosite:") < 0, "no geosite list for " + region);
		assertEq(r.rules[length(r.rules) - 1].outboundTag, "direct");
	}
});

test("routing mode: bypass-local default region ru", function() {
	let r = buildRouting({ ipv6_block: "0" });
	assertEq(r.rules[0].ip, ["geoip:private", "geoip:ru"]);
	assertEq(r.rules[1].domain, ["geosite:private", "geosite:category-ru"]);
});

// Обещание дашборда: не выбрал bypass-local — geoip:<region>/geosite:<region> в direct не уходят
// вовсе (и ядерный обход выключается вместе с ними, см. directBypass в lib/bypass.uc).
test("region geo goes direct only in bypass-local", function() {
	for (let mode in ["global", "gfwlist"]) {
		let r = buildRouting({ routing_mode: mode, local_region: "ru" });
		for (let rule in r.rules) {
			if (rule.outboundTag != "direct")
				continue;
			for (let v in (rule.ip || []))
				assert(v != "geoip:ru", "no geoip:ru direct rule in " + mode);
			for (let v in (rule.domain || []))
				assert(v != "geosite:category-ru", "no geosite:category-ru direct rule in " + mode);
		}
	}
});

test("routing region other: drops region geo, private direct, default by mode", function() {
	let r = buildRouting({ local_region: "other", routing_mode: "bypass-local", ipv6_block: "0" });
	assertEq(r.rules[0].ip, ["geoip:private"]);
	assertEq(r.rules[0].outboundTag, "direct");
	assertEq(r.rules[1].domain, ["geosite:private"]);
	assertEq(r.rules[1].outboundTag, "direct");
	assertEq(r.rules[length(r.rules) - 1].network, "tcp,udp");
	assertEq(r.rules[length(r.rules) - 1].outboundTag, "proxy");
});

test("routing region other: ipv6 block kept first", function() {
	let r = buildRouting({ local_region: "other", routing_mode: "bypass-local", ipv6_block: "1" });
	assertEq(r.rules[0].ip, ["::/0"]);
	assertEq(r.rules[0].outboundTag, "block");
	assertEq(r.rules[1].ip, ["geoip:private"]);
	assertEq(r.rules[length(r.rules) - 1].outboundTag, "proxy");
});

test("routing region other: custom lists drive split, no region geo category", function() {
	let r = buildRouting({
		local_region: "other", routing_mode: "bypass-local", ipv6_block: "0",
		custom_direct: "a.com", custom_proxy: "b.com",
	});
	assertEq(r.rules[0].domain, ["a.com"]);
	assertEq(r.rules[0].outboundTag, "direct");
	assertEq(r.rules[1].domain, ["b.com"]);
	assertEq(r.rules[1].outboundTag, "proxy");
	for (let rule in r.rules) {
		if (exists(rule, "ip"))
			for (let v in rule.ip)
				assert(index(v, "geoip:other") < 0, "no geoip:other category");
		if (exists(rule, "domain"))
			for (let v in rule.domain)
				assert(index(v, ":other") < 0, "no geosite:other category");
	}
});

test("routing region other + gfwlist: no geolocation-!other, default direct", function() {
	let r = buildRouting({ local_region: "other", routing_mode: "gfwlist", custom_proxy: "x.com" });
	for (let rule in r.rules)
		if (exists(rule, "domain"))
			for (let v in rule.domain)
				assert(index(v, "geolocation-!") < 0, "no geolocation-! list for other");
	assertEq(r.rules[length(r.rules) - 1].outboundTag, "direct");
});

test("dns region other: split direct private only, no geosite:other", function() {
	let d = buildDns({ mode: "split", direct_dns: "1.1.1.1", doh_url: "https://1.1.1.1/dns-query" }, "other", "1");
	assertEq(d.servers[0].domains, ["geosite:private"]);
	assertEq(d.servers[1], "https://1.1.1.1/dns-query");
	assertEq(d.queryStrategy, "UseIPv4");
});

test("generate dies without server", function() {
	assertThrows(function() { generate({ global: {} }); });
});

test("transparent dns adds dns-in inbound, dns-out outbound, first routing rule", function() {
	let out = generate({
		global: { tproxy_port: 12345, routing_mode: "bypass-local", local_region: "ru" },
		server: SERVER_A,
		dns: { mode: "split", direct_dns: "77.88.8.8", doh_url: "https://1.1.1.1/dns-query" },
		dns_transparent: true,
	});
	let dnsIn = null;
	for (let ib in out.inbounds) if (ib.tag == "dns-in") dnsIn = ib;
	assert(dnsIn != null, "dns-in inbound present");
	assertEq(dnsIn.protocol, "dokodemo-door");
	assertEq(dnsIn.port, 5300);
	let dnsOut = null;
	for (let ob in out.outbounds) if (ob.tag == "dns-out") dnsOut = ob;
	assert(dnsOut != null, "dns-out outbound present");
	assertEq(dnsOut.protocol, "dns");
	assertEq(out.routing.rules[0].inboundTag, ["dns-in"]);
	assertEq(out.routing.rules[0].outboundTag, "dns-out");
});

test("no transparent dns by default (golden unaffected)", function() {
	let out = generate(cfg({ tproxy_port: 12345, routing_mode: "bypass-local", local_region: "ru" }, SERVER_A));
	for (let ib in out.inbounds) assert(ib.tag != "dns-in", "no dns-in without flag");
	for (let ob in out.outbounds) assert(ob.tag != "dns-out", "no dns-out without flag");
});

const STAGE4_CFG = {
	global: { tproxy_port: 12345, routing_mode: "bypass-local", local_region: "ru", log_level: "warning", ipv6_block: "1" },
	server: SERVER_A,
	anti_dpi: { xhttp_padding: "1" },
	dns: { mode: "split", direct_dns: "223.5.5.5", doh_url: "https://1.1.1.1/dns-query" },
};

test("stage-4 config matches golden snapshot", function() {
	let golden = json(readfile("test/fixtures/xray_stage4.json"));
	assertEq(generate(STAGE4_CFG), golden);
});

test("ipv6 block adds blackhole rule first", function() {
	let r = buildRouting({ ipv6_block: "1", routing_mode: "bypass-local" });
	assertEq(r.rules[0].ip, ["::/0"]);
	assertEq(r.rules[0].outboundTag, "block");
});

test("no ipv6 rule when ipv6_block off", function() {
	let r = buildRouting({ routing_mode: "bypass-local", ipv6_block: "0" });
	assertEq(r.rules[0].outboundTag, "direct");
});

// Опцию из UCI удаляет сама форма LuCI, когда значение совпало с default; трактовать это как
// «выключено» значило бы снимать блок ::/0 после обычного Save & Apply.
test("ipv6 block stays on when the option is missing", function() {
	let r = buildRouting({ routing_mode: "bypass-local" });
	assertEq(r.rules[0].ip, ["::/0"]);
	assertEq(r.rules[0].outboundTag, "block");
	assertEq(buildDns({}, "ru", null).queryStrategy, "UseIPv4");
});

test("routing pins direct_dns resolver to direct (bootstrap)", function() {
	let r = buildRouting({ routing_mode: "bypass-local", local_region: "ru", ipv6_block: "1" }, "77.88.8.8");
	// direct_dns-правило идёт ПЕРЕД ipv6-block и geo -> первым
	assertEq(r.rules[0].ip, ["77.88.8.8"]);
	assertEq(r.rules[0].outboundTag, "direct");
});

test("routing without direct_dns arg unchanged (backward compat)", function() {
	let r = buildRouting({ routing_mode: "bypass-local", local_region: "ru", ipv6_block: "0" });
	assertEq(r.rules[0].ip, ["geoip:private", "geoip:ru"]);
});

test("generate pins direct_dns from dns config to direct", function() {
	let out = generate({
		global: { routing_mode: "bypass-local", local_region: "ru" },
		server: SERVER_A,
		dns: { direct_dns: "77.88.8.8", doh_url: "https://1.1.1.1/dns-query" },
	});
	let pinned = false;
	for (let rule in out.routing.rules)
		if (exists(rule, "ip") && index(rule.ip, "77.88.8.8") >= 0 && rule.outboundTag == "direct")
			pinned = true;
	assert(pinned, "direct_dns pinned to direct outbound");
});

test("custom direct precedes ipv6 block (whitelist overrides ::/0)", function() {
	let r = buildRouting({
		routing_mode: "bypass-local", local_region: "ru", ipv6_block: "1",
		custom_direct: "2001:db8::1\nexample.com",
	});
	let blockIdx = null, directIp6Idx = null, directDomIdx = null, i = 0;
	for (let rule in r.rules) {
		if (rule.outboundTag == "block" && exists(rule, "ip") && index(rule.ip, "::/0") >= 0) blockIdx = i;
		if (rule.outboundTag == "direct" && exists(rule, "ip") && index(rule.ip, "2001:db8::1") >= 0) directIp6Idx = i;
		if (rule.outboundTag == "direct" && exists(rule, "domain") && index(rule.domain, "example.com") >= 0) directDomIdx = i;
		i++;
	}
	assert(directIp6Idx != null && blockIdx != null, "both rules present");
	assert(directIp6Idx < blockIdx, "custom direct ipv6 before ::/0 block");
	assert(directDomIdx < blockIdx, "custom direct domain before ::/0 block");
});

test("dns split: direct for region, doh fallback", function() {
	let d = buildDns({ direct_dns: "223.5.5.5", doh_url: "https://1.1.1.1/dns-query" }, "ru", "1");
	assertEq(d.servers[0].address, "223.5.5.5");
	assertEq(d.servers[0].domains, ["geosite:private", "geosite:category-ru"]);
	assertEq(d.servers[1], "https://1.1.1.1/dns-query");
	assertEq(d.queryStrategy, "UseIPv4");
});

test("dns queryStrategy UseIP when ipv6 allowed", function() {
	let d = buildDns({}, "ru", "0");
	assertEq(d.queryStrategy, "UseIP");
});

test("dns mode doh: single DoH server, no direct region resolve", function() {
	let d = buildDns({ mode: "doh", direct_dns: "223.5.5.5", doh_url: "https://1.1.1.1/dns-query" }, "ru", "1");
	assertEq(d.servers, ["https://1.1.1.1/dns-query"]);
	assertEq(d.queryStrategy, "UseIPv4");
});

test("dns resolves VPN server domain directly (bootstrap, split)", function() {
	let d = buildDns({ direct_dns: "77.88.8.8", doh_url: "https://1.1.1.1/dns-query" }, "ru", "1",
		{ address: "tds.vpnon-connect.tech" });
	// домен сервера — первым в direct-резолвере, чтобы туннель поднялся без резолва через себя
	assertEq(d.servers[0].address, "77.88.8.8");
	assertEq(d.servers[0].domains[0], "full:tds.vpnon-connect.tech");
	assert(index(d.servers[0].domains, "geosite:category-ru") >= 0, "region resolve kept");
});

test("dns bootstrap also in doh mode", function() {
	let d = buildDns({ mode: "doh", direct_dns: "77.88.8.8", doh_url: "https://1.1.1.1/dns-query" }, "ru", "1",
		{ address: "tds.vpnon-connect.tech" });
	assertEq(d.servers[0].domains, ["full:tds.vpnon-connect.tech"]);
	assertEq(d.servers[0].address, "77.88.8.8");
	assertEq(d.servers[1], "https://1.1.1.1/dns-query");
});

test("dns no bootstrap entry for IP-address server", function() {
	let d = buildDns({ direct_dns: "77.88.8.8", doh_url: "https://1.1.1.1/dns-query" }, "ru", "1",
		{ address: "203.0.113.5" });
	assertEq(d.servers[0].domains, ["geosite:private", "geosite:category-ru"]);
});

test("DNS backup preflight rejects invalid or Google URLs without reading the Xray version", function() {
	function unexpected() { die("unexpected Xray version read"); }
	assertEq(validateDohBackup({ doh_url: "localhost" }, unexpected), null);
	assertEq(validateDohBackup({ doh_backup: "0", doh_url: "localhost" }, unexpected), null);
	for (let url in [
		"localhost", "http://resolver.example/dns-query", "https+local://resolver.example/dns-query",
		"https:///dns-query", "https://resolver..example/dns-query", "https://resolver.example:65536/dns-query",
		"https://user@resolver.example/dns-query", "https://resolver.example/%ZZ",
		"https://DNS.Google.:443/dns-query", "https://8.8.8.8./dns-query", "https://8.8.4.4/dns-query",
		"https://0x8080808/dns-query", "https://[::ffff:8.8.8.8]/dns-query",
		"https://[2001:4860:4860:0:0:0:0:8844]/dns-query",
	])
		assertEq(validateDohBackup({ doh_backup: "1", doh_url: url }, unexpected), "invalid_doh_backup_url", url);
});

test("DNS backup requires a verified or newer Xray version", function() {
	let dns = { doh_backup: "1" };
	for (let version in [null, "Xray 26.9.99", "Xray 26.10.30", "Xray 26.10.31-dev", "unknown"])
		assertEq(validateDohBackup(dns, () => version), "doh_backup_xray_unsupported");
	for (let version in ["Xray 26.10.31 (Xray, Penetrates Everything.) a4a3dff", "Xray 26.11.2", "Xray 27.1.1"])
		assertEq(validateDohBackup(dns, () => version), null);
	for (let url in ["https://resolver.example:8443/dns-query?opaque=%20", "https://1.1.1.1/dns-query",
		"https://[2001:db8::1]/dns-query"])
		assertEq(validateDohBackup({ doh_backup: true, doh_url: url }, () => "Xray 26.10.31"), null, url);
});

test("live DNS backup is sequential and only service DoH tags bypass routing exceptions", function() {
	let primary = "https://8.8.4.5/custom", direct = "8.8.4.5";
	let server = { ...SERVER_A, address: "vpn.example" };
	for (let mode in ["split", "doh"]) {
		let dns = { mode: mode, doh_url: primary, direct_dns: direct, doh_backup: "1" };
		let config = { server: server, dns: dns, dns_transparent: true,
			global: { routing_mode: "gfwlist", local_region: "cn", custom_direct: "8.8.4.5\n8.8.8.8" } };
		let generated = generate(config);
		let domains = mode == "split" ? ["full:vpn.example", "geosite:private", "geosite:cn"] : ["full:vpn.example"];
		assertEq(generated.dns, { servers: [
			{ address: direct, domains: domains, skipFallback: true },
			{ address: primary, tag: "doh-primary", timeoutMs: 4000, domains: domains, skipFallback: true, finalQuery: true },
			{ address: primary, tag: "doh-primary", timeoutMs: 4000 },
			{ address: "https://8.8.8.8/dns-query", tag: "doh-backup", timeoutMs: 4000 },
		], queryStrategy: "UseIPv4" });
		assertEq(generated.routing.rules[0], { type: "field", inboundTag: ["dns-in"], outboundTag: "dns-out" });
		assertEq(generated.routing.rules[1],
			{ type: "field", inboundTag: ["doh-primary", "doh-backup"], outboundTag: "proxy" });
		assertEq(generated.routing.rules[3], { type: "field", ip: [direct], outboundTag: "direct" });
		let probe = generateProbe(config);
		dns.doh_backup = "0";
		assertEq(probe, generateProbe(config), "probes must not opt in");
		let legacy = generate(config);
		delete dns.doh_backup;
		assertEq(generate(config), legacy, "missing and explicit opt-out are identical");
		assertEq(legacy.dns.servers, [{ address: direct, domains: domains, skipFallback: true }, primary]);
		assertEq(legacy.routing.rules[1].inboundTag, ["tproxy-in", "socks-test"]);
	}
});

test("a potentially localhost Direct DNS client adds Xray's implicit rules only to the final primary", function() {
	let primary = "https://1.1.1.1/dns-query";
	let local = ["regexp:^[^.]+$", "domain:local", "domain:localdomain", "domain:localhost", "domain:lan",
		"domain:home.arpa", "domain:example", "domain:invalid", "domain:test"];
	for (let mode in ["split", "doh"]) {
		let explicit = mode == "split" ? ["full:vpn.example", "geosite:private"] : ["full:vpn.example"];
		for (let address in ["localhost", "LoCaLhOsT", "[ \tlocalhost\u00a0]", "localhost#", "env:TEST_DIRECT_DNS",
			"127.0.0.1", "localhost.", "https+local://localhost/dns-query"]) {
			let dns = { mode: mode, direct_dns: address };
			let servers = buildDns(dns, "other", "1", { address: "vpn.example" }, true).servers;
			let restricted = index(["127.0.0.1", "localhost.", "https+local://localhost/dns-query"], address) < 0
				? [...local, ...explicit] : explicit;
			assertEq(servers, [
				{ address: address, domains: explicit, skipFallback: true },
				{ address: primary, tag: "doh-primary", timeoutMs: 4000, domains: restricted,
					skipFallback: true, finalQuery: true },
				{ address: primary, tag: "doh-primary", timeoutMs: 4000 },
				{ address: "https://8.8.8.8/dns-query", tag: "doh-backup", timeoutMs: 4000 },
			], mode + ": " + address);
			assertEq(buildDns(dns, "other", "1", { address: "vpn.example" }).servers,
				[{ address: address, domains: explicit, skipFallback: true }, primary], mode + ": opt-out");
		}
	}
});

test("DNS backup without a bootstrap domain never adds a Direct DNS client in doh mode", function() {
	let server = { ...SERVER_A, address: "203.0.113.5" };
	let config = { server: server, dns: { mode: "doh", direct_dns: "localhost", doh_backup: "1" } };
	assertEq(generate(config).dns.servers, [
		{ address: "https://1.1.1.1/dns-query", tag: "doh-primary", timeoutMs: 4000 },
		{ address: "https://8.8.8.8/dns-query", tag: "doh-backup", timeoutMs: 4000 },
	]);
	config.dns.doh_url = "https+local://resolver.example/dns-query";
	assertThrows(() => generate(config));
	config.dns.doh_backup = "0";
	assertEq(generate(config).dns.servers, ["https+local://resolver.example/dns-query"]);
});

test("xhttp padding omitted by default", function() {
	let out = generate(cfg({ tproxy_port: 1 }, SERVER_A));
	assert(!exists(out.outbounds[0].streamSettings.xhttpSettings, "xPaddingBytes"), "no padding by default");
});

test("custom direct/proxy lists become routing rules in split mode", function() {
	let r = buildRouting({
		routing_mode: "bypass-local", local_region: "ru",
		custom_direct: "example.com\n1.2.3.0/24\ngeosite:netflix",
		custom_proxy: "geoip:us\nblocked.example",
	});
	// порядок: custom direct(domains), custom direct(ips), custom proxy(domains), custom proxy(ips), затем режим
	assertEq(r.rules[0].domain, ["example.com", "geosite:netflix"]);
	assertEq(r.rules[0].outboundTag, "direct");
	assertEq(r.rules[1].ip, ["1.2.3.0/24"]);
	assertEq(r.rules[1].outboundTag, "direct");
	assertEq(r.rules[2].domain, ["blocked.example"]);
	assertEq(r.rules[2].outboundTag, "proxy");
	assertEq(r.rules[3].ip, ["geoip:us"]);
	assertEq(r.rules[3].outboundTag, "proxy");
});

test("wildcard *.domain becomes xray domain: rule", function() {
	let r = buildRouting({
		routing_mode: "bypass-local", local_region: "ru",
		custom_direct: "*.frontier.com\nplain.com",
		custom_proxy: "*.example.org",
	});
	assertEq(r.rules[0].domain, ["domain:frontier.com", "plain.com"]);
	assertEq(r.rules[0].outboundTag, "direct");
	assertEq(r.rules[1].domain, ["domain:example.org"]);
	assertEq(r.rules[1].outboundTag, "proxy");
});

test("invalid custom entries are skipped, valid neighbours kept", function() {
	let r = buildRouting({
		routing_mode: "bypass-local", local_region: "ru",
		custom_direct: "*.\nkeep.com\nhttps://x.com\n10.0.0.0/33\nGEOSITE:Netflix",
		custom_proxy: "localhost, 1.2.3.4, *.ru, Full:x.org, ::ffff:1.2.3.4",
	});
	assertEq(r.rules[0].domain, ["keep.com", "geosite:Netflix"]);
	assertEq(r.rules[1].domain, ["domain:ru", "full:x.org"]);
	assertEq(r.rules[2].ip, ["1.2.3.4", "::ffff:1.2.3.4"]);
	assertEq(r.rules[2].outboundTag, "proxy");
});

test("test_socks adds localhost socks inbound", function() {
	let out = generate({ global: { tproxy_port: 12345 }, server: SERVER_A, test_socks: true });
	assertEq(length(out.inbounds), 2);
	assertEq(out.inbounds[1].tag, "socks-test");
	assertEq(out.inbounds[1].listen, "127.0.0.1");
	assertEq(out.inbounds[1].port, 10808);
	assertEq(out.inbounds[1].protocol, "socks");
});

test("no socks inbound by default", function() {
	let out = generate(cfg({ tproxy_port: 1 }, SERVER_A));
	assertEq(length(out.inbounds), 1);
	assertEq(out.inbounds[0].tag, "tproxy-in");
});

test("custom lists override every routing preset", function() {
	for (let mode in ["global", "bypass-local", "gfwlist"]) {
		let r = buildRouting({ routing_mode: mode, custom_direct: "example.com\n198.51.100.0/24",
			custom_proxy: "x.com\n203.0.113.0/24", ipv6_block: "1" });
		assertEq(r.rules[0].domain, ["example.com"]);
		assertEq(r.rules[0].inboundTag, ["tproxy-in", "socks-test"]);
		assertEq(r.rules[0].outboundTag, "direct");
		assertEq(r.rules[1].ip, ["198.51.100.0/24"]);
		assertEq(r.rules[2].domain, ["x.com"]);
		assertEq(r.rules[2].outboundTag, "proxy");
		assertEq(r.rules[3].ip, ["203.0.113.0/24"]);
		assertEq(r.rules[4].outboundTag, "block");
	}
});

test("custom proxy cannot hijack bootstrap DNS or health identity", function() {
	let out = generate({ global: { routing_mode: "global", custom_proxy: "8.8.8.8" },
		server: SERVER_A, dns: { direct_dns: "8.8.8.8" },
		health: { port: 12099, credentials: { user: "0123456789abcdef0123456789abcdef", pass: "abcdef0123456789abcdef0123456789" } } });
	assertEq(out.routing.rules[0].inboundTag, ["health"]);
	assertEq(out.routing.rules[0].outboundTag, "proxy");
	assertEq(out.routing.rules[1].inboundTag, ["tproxy-in", "socks-test"]);
	assertEq(out.routing.rules[1].ip, ["8.8.8.8"]);
	assertEq(out.routing.rules[1].outboundTag, "proxy");
	assertEq(out.routing.rules[2].ip, ["8.8.8.8"]);
	assertEq(out.routing.rules[2].outboundTag, "direct");
	assert(!exists(out.routing.rules[2], "inboundTag"), "bootstrap is independent of user inbound lists");
});

test("explicit direct reserve validates the effective DNS profile", function() {
	let version = () => "Xray 26.10.31";
	let legacy = { direct_dns: "localhost", doh_url: "https+local://resolver.example/q", direct_dns_backup: "" };
	assertEq(validateDnsProfile(legacy, () => die("legacy must not check Xray")), null);
	let dns = { direct_dns: "10.1.2.3", direct_dns_backup: "10.1.2.4", doh_url: "https://resolver.example:8443/x" };
	assertEq(validateDnsProfile(dns, version), null);
	assertEq(validateDnsProfile(dns, () => "Xray 26.10.30"), "direct_dns_backup_xray_unsupported");
	assertEq(validateDnsProfile(dns, version, ["10.1.2.4"]), "invalid_direct_dns_backup");
	assertEq(validateDnsProfile(dns, version, [], { tproxy_port: "15355" }), "direct_dns_port_conflict");
	for (let reserve in ["", "10.1.2.3", "127.1.2.3", "224.1.2.3", "0.0.0.0", "10.1.2.04", "2001:db8::2", "resolver.example"])
		assertEq(validateDnsProfile({ ...dns, direct_dns_backup: reserve }, version),
			reserve == "" ? null : "invalid_direct_dns_backup");
	assertEq(validateDnsProfile({ ...dns, doh_url: "https+local://resolver.example/q" }, version), "invalid_direct_dns_backup_doh_url");
});

test("independent DNS uses fixed tunnel relays and isolates the exact direct scope", function() {
	let server = { ...SERVER_A, address: "vpn.example" };
	let config = { server, dns_transparent: true, global: { local_region: "ru", custom_direct: "my-host.example" },
		dns: { mode: "split", direct_dns: "10.1.2.3", direct_dns_backup: "10.1.2.4",
			doh_url: "https://resolver.example.:8443/q", doh_backup: "1" } };
	let front = generateDirectDns(config), backend = generate(config);
	assertEq(front.dns.servers[0].domains, ["full:vpn.example", "geosite:private", "geosite:category-ru"]);
	assertEq(front.dns.servers[1].domains, front.dns.servers[0].domains);
	assert(front.dns.servers[0].skipFallback && front.dns.servers[1].skipFallback && front.dns.servers[1].finalQuery);
	assertEq(front.dns.servers[0].timeoutMs, 800);
	assertEq(front.outbounds[0].protocol, "blackhole");
	assertEq(front.inbounds[0].port, 5301);
	assert(!length(filter(backend.inbounds, item => item.tag == "dns-in")));
	let relays = filter(backend.inbounds, item => substr(item.tag, 0, 6) == "relay-");
	assertEq(map(relays, item => [item.listen, item.port, item.settings.address, item.settings.port]),
		[["127.0.0.1", 15354, "resolver.example.", 8443], ["127.0.0.1", 15355, "8.8.8.8", 443]]);
	config.dns.mode = "doh";
	assertEq(generateDirectDns(config).dns.servers[1].domains, ["full:vpn.example"]);
	config.server.address = "203.0.113.9";
	assertEq(map(generateDirectDns(config).dns.servers, item => item.tag), ["doh-primary", "doh-backup"]);
	config.dns.direct_dns_backup = "";
	assertEq(generateDirectDns(config), null);
	assertEq(filter(generate(config).inbounds, item => item.tag == "dns-in")[0].port, 5300);
});

exit(run());
