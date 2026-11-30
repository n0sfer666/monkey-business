// Генератор Xray-конфига из структуры (как из UCI) + нормализованного server-объекта.
// Вход: { global, server, dns? }. Выход: generate() -> object, generateJson() -> string.
//
// global: { tproxy_port, routing_mode, local_region, log_level, ... }
//   routing_mode: "bypass-local" | "global" | "gfwlist"
// server: контракт из src/parser/subscription.uc
//
// Сборка секций живёт рядом: inbounds.uc, outbounds.uc, routing.uc, dns.uc. Здесь — только их
// склейка в конфиг и порядок, в котором секции влияют друг на друга.

import { isTrue } from "../lib/val.uc";
import { normalizeRules, domainName } from "../lib/corporate.uc";
import { buildDiagnosticInbound, buildInbound, buildCorporateInbound, buildSocksTestInbound, buildDnsInbound, DNS_INBOUND_PORT } from "./inbounds.uc";
import { buildProxyOutbound } from "./outbounds.uc";
import { buildRouting } from "./routing.uc";
import { buildDns, DOH_PRIMARY_TAG, DOH_BACKUP_TAG, DIRECT_PRIMARY_TAG, DIRECT_RESERVE_TAG } from "./dns.uc";
import { dohBackupEnabled, parseDoh } from "./doh-backup.uc";
import { DIRECT_DNS_PORT, DIRECT_DNS_RELAY, DIRECT_DNS_DEFAULT, directDnsEnabled } from "./direct-dns.uc";

function field(match, outboundTag) { return { type: "field", ...match, outboundTag }; }

function corporateRules(config) {
	let checked = normalizeRules(config.corporate_rules || [], config.local_addresses);
	if (length(checked.errors)) die("invalid corporate rules");
	return checked.rules;
}

function dnsOutbound(rules) {
	let names = {};
	for (let rule in rules)
		if (!rule.enabled && domainName(rule.address) != null) names["full:" + rule.address] = true;
	let domains = keys(names), settings = {};
	if (length(domains))
		settings = { address: "127.0.0.1", port: 15353,
			rules: [{ action: "direct", qType: "1,28", domain: domains }] };
	return { tag: "dns-out", protocol: "dns", settings };
}

function directUpstreams(servers) {
	return filter(servers, server => type(server) == "object" && (server.tag == DIRECT_PRIMARY_TAG || server.tag == DIRECT_RESERVE_TAG));
}

function directServerRule(server) {
	return field({ inboundTag: [server.tag], ip: [server.address], port: "53", network: "udp" }, "direct");
}

function dohRelays(servers) {
	let relays = [];
	for (let server in servers) {
		let slot = index([DOH_PRIMARY_TAG, DOH_BACKUP_TAG], server.tag);
		if (slot < 0) continue;
		let endpoint = parseDoh(server.address);
		if (endpoint == null) die("invalid_direct_dns_backup_doh_url");
		push(relays, { ...endpoint, tag: server.tag, portLocal: DIRECT_DNS_RELAY[slot] });
	}
	return relays;
}

function generateDirectDns(config) {
	if (!isTrue(config.dns_transparent) || !directDnsEnabled(config.dns)) return null;
	let g = config.global || {}, dns = buildDns(config.dns, g.local_region || "ru", g.ipv6_block,
		config.server, dohBackupEnabled(config.dns));
	let outbounds = [
		{ tag: "block", protocol: "blackhole", settings: {} },
		{ tag: "direct", protocol: "freedom", settings: {} },
		dnsOutbound(corporateRules(config))
	];
	let rules = [field({ inboundTag: ["dns-in"] }, "dns-out"), ...map(directUpstreams(dns.servers), directServerRule)];
	for (let relay in dohRelays(dns.servers)) {
		let tag = "relay-" + relay.tag;
		push(outbounds, { tag, protocol: "freedom", settings: {
			redirect: "127.0.0.1:" + relay.portLocal,
			finalRules: [{ action: "allow", ip: ["127.0.0.1/32"] }]
		} });
		// Xray supplies this tag for the built-in DoH client, not for packets from LAN.
		push(rules, field({ inboundTag: [relay.tag], network: "tcp", port: "" + relay.port }, tag));
	}
	return { log: { loglevel: "warning" }, inbounds: [buildDnsInbound(DIRECT_DNS_PORT, config.dns)],
		outbounds, dns, routing: { rules } };
}

function generate(config) {
	let g = config.global || {};
	let s = config.server;
	if (s == null)
		die("generate: missing server");

	let anti = config.anti_dpi || {};
	let opts = { xhttpPadding: anti.xhttp_padding, socksCredentials: config.hysteria_credentials };
	let corporate = corporateRules(config);

	let inbounds = [buildInbound(g)];
	if (length(corporate)) push(inbounds, buildCorporateInbound(g));
	if (isTrue(config.test_socks))
		push(inbounds, buildSocksTestInbound());

	let outbounds = [
		buildProxyOutbound(s, opts),
		{ tag: "direct", protocol: "freedom", settings: {} },
		{ tag: "block", protocol: "blackhole", settings: {} },
	];

	let backup = dohBackupEnabled(config.dns), isolated = directDnsEnabled(config.dns);
	let dns = config.dns == null ? null : buildDns(config.dns, g.local_region || "ru", g.ipv6_block, s, backup);
	let routing = buildRouting(g, config.dns != null ? (config.dns.direct_dns || DIRECT_DNS_DEFAULT) : null,
		length(corporate), backup || isolated ? [DOH_PRIMARY_TAG, DOH_BACKUP_TAG] : null);
	if (isolated) {
		unshift(routing.rules, ...map(directUpstreams(dns.servers), directServerRule));
		if (isTrue(config.dns_transparent))
			for (let relay in dohRelays(dns.servers)) {
				let tag = "relay-" + relay.tag;
				push(inbounds, { tag, listen: "127.0.0.1", port: relay.portLocal, protocol: "dokodemo-door",
					settings: { address: relay.host, port: relay.port, network: "tcp" } });
				unshift(routing.rules, field({ inboundTag: [tag] }, "proxy"));
			}
	}

	// прозрачный DNS: dns-инбаунд -> dns-аутбаунд (резолв через dns-модуль со сплитом).
	// правило dns-in ставится ПЕРВЫМ, чтобы DNS всегда уходил в dns-out (а не под общие правила).
	if (isTrue(config.dns_transparent) && !isolated) {
		push(inbounds, buildDnsInbound(config.dns_port || DNS_INBOUND_PORT, config.dns || {}));
		push(outbounds, dnsOutbound(corporate));
		unshift(routing.rules, field({ inboundTag: ["dns-in"] }, "dns-out"));
	}

	if (config.health != null) {
		push(inbounds, buildDiagnosticInbound("health", config.health.port, config.health.credentials));
		unshift(routing.rules, { type: "field", inboundTag: ["health"], outboundTag: "proxy" });
	}
	let out = {
		log: { loglevel: g.log_level || "warning" },
		inbounds: inbounds,
		outbounds: outbounds,
		routing: routing,
	};

	if (dns != null) out.dns = dns;

	return out;
}

// Лёгкий конфиг для эфемерной пробы одного кандидата: socks-inbound -> proxy(candidate), без tproxy/
// firewall/kill-switch. Резолв домена сервера идёт напрямую (direct_dns в direct + full:<домен> в dns),
// всё остальное из socks -> в туннель. Проба (curl через socks к иностранному IP) проверяет реальный
// проход трафика, а не только TCP-connect. probe_port по умолчанию 10809 (боевой socks-test = 10808).
function generateProbe(config) {
	let s = config.server;
	if (s == null)
		die("generateProbe: missing server");
	let g = config.global || {};
	let dns = config.dns || {};
	let region = g.local_region || "ru";
	let directDns = dns.direct_dns || "77.88.8.8";
	let dnsConfig = buildDns(dns, region, g.ipv6_block, s);
	return {
		log: { loglevel: "warning" },
		inbounds: [{
			tag: "probe", listen: "127.0.0.1", port: config.probe_port || 10809,
			protocol: "socks", settings: { udp: false },
		}],
		outbounds: [
			// hysteria-кандидат пробуется через свой эфемерный клиент на отдельном socks-порту, чтобы
			// не трогать боевой 10810 работающего туннеля.
			buildProxyOutbound(s, { socksPort: config.hysteria_socks_port }),
			{ tag: "direct", protocol: "freedom", settings: {} },
		],
		routing: { domainStrategy: "IPIfNonMatch", rules: [
			// Inbound identity takes precedence over every destination exception.
			{ type: "field", inboundTag: ["probe"], outboundTag: "proxy" },
			...map(directUpstreams(dnsConfig.servers), directServerRule),
			{ type: "field", ip: [directDns], outboundTag: "direct" },
		] },
		dns: dnsConfig
	};
}

function generateJson(config) {
	return sprintf("%.J", generate(config));
}

function generateDiagnostics(config) {
	if (type(config.candidates) != "array" || !length(config.candidates) || length(config.candidates) > 200)
		die("invalid_diagnostic_scope");
	let inbounds = [], outbounds = [], rules = [], domains = [], ports = {};
	for (let i = 0; i < length(config.candidates); i++) {
		let candidate = config.candidates[i];
		if (exists(ports, candidate.port)) die("duplicate_diagnostic_port");
		ports[candidate.port] = true;
		let tag = "candidate-" + i;
		push(inbounds, buildDiagnosticInbound(tag, candidate.port, candidate.credentials));
		let outbound = buildProxyOutbound(candidate.server, { socksPort: candidate.bridge_port, socksCredentials: candidate.bridge_credentials });
		outbound.tag = tag;
		push(outbounds, outbound);
		push(rules, { type: "field", inboundTag: [tag], outboundTag: tag });
		let address = candidate.server.address;
		if (match(address, /^[0-9.]+$/) == null && index(address, ":") < 0 && index(domains, "full:" + address) < 0)
			push(domains, "full:" + address);
	}
	let dns = config.dns || {};
	let resolver = dns.direct_dns || "77.88.8.8";
	// DNS generated by Xray is outside all candidate inbounds.
	push(outbounds, { tag: "direct", protocol: "freedom", settings: {} });
	push(rules, { type: "field", ip: [resolver], outboundTag: "direct" });
	push(rules, { type: "field", network: "tcp,udp", outboundTag: "direct" });
	return { log: { loglevel: "warning" }, inbounds: inbounds, outbounds: outbounds,
		routing: { domainStrategy: "IPIfNonMatch", rules: rules },
		dns: { queryStrategy: "UseIPv4", servers: [{ address: resolver, domains: domains }] } };
}

export { generate, generateJson, generateDirectDns, generateProbe, generateDiagnostics };
