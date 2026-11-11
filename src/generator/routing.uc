// Правила маршрутизации: режимы сплита, custom-списки пользователя, порядок правил.
// Порядок здесь — это и есть сплит, поэтому он собран в одном месте.

import { isTrueByDefault, isIpLike } from "../lib/val.uc";
import { MATCHER, entries, checkEntry } from "../lib/rules.uc";

import { normalizeRules, orderedRules } from "../lib/corporate.uc";

const GEOSITE_REGION = { ru: "category-ru", cn: "cn", ir: "category-ir" };
const GFW_TAG = { cn: "gfw" };

function geositeRegion(region) {
	return GEOSITE_REGION[region] || region;
}

// строки (через \n или ,) -> { domains:[...], ips:[...] }; поддержка geoip:/geosite:
function classifyList(str) {
	let domains = [], ips = [];
	for (let e in entries(str)) {
		let t = e.value;
		if (checkEntry(t) != null)
			continue;
		let geo = match(t, /^(geosite|geoip):(.*)$/i);
		let m = match(t, MATCHER);
		if (geo != null)
			push(lc(geo[1]) == "geosite" ? domains : ips, lc(geo[1]) + ":" + geo[2]);
		else if (m != null)
			push(domains, lc(m[1]) + ":" + m[2]);
		else if (substr(t, 0, 2) == "*.")
			push(domains, "domain:" + substr(t, 2));
		else if (isIpLike(t) || index(t, ":") >= 0)
			push(ips, t);
		else
			push(domains, t);
	}
	return { domains: domains, ips: ips };
}

function customRules(g) {
	let rules = [];
	let cd = classifyList(g.custom_direct);
	let cp = classifyList(g.custom_proxy);
	if (length(cd.domains)) push(rules, { type: "field", domain: cd.domains, outboundTag: "direct" });
	if (length(cd.ips)) push(rules, { type: "field", ip: cd.ips, outboundTag: "direct" });
	if (length(cp.domains)) push(rules, { type: "field", domain: cp.domains, outboundTag: "proxy" });
	if (length(cp.ips)) push(rules, { type: "field", ip: cp.ips, outboundTag: "proxy" });
	return rules;
}

function modeRules(mode, region, other) {
	if (mode == "global")
		return [
			{ type: "field", ip: ["geoip:private"], outboundTag: "direct" },
			{ type: "field", network: "tcp,udp", outboundTag: "proxy" },
		];
	if (mode == "gfwlist") {
		let rules = [ { type: "field", ip: ["geoip:private"], outboundTag: "direct" } ];
		if (GFW_TAG[region])
			push(rules, { type: "field", domain: ["geosite:" + GFW_TAG[region]], outboundTag: "proxy" });
		push(rules, { type: "field", network: "tcp,udp", outboundTag: "direct" });
		return rules;
	}
	let directIps = other ? ["geoip:private"] : ["geoip:private", "geoip:" + region];
	let directDomains = other ? ["geosite:private"] : ["geosite:private", "geosite:" + geositeRegion(region)];
	return [
		{ type: "field", ip: directIps, outboundTag: "direct" },
		{ type: "field", domain: directDomains, outboundTag: "direct" },
		{ type: "field", network: "tcp,udp", outboundTag: "proxy" },
	];
}

function buildRouting(g, directDns, corporate, localAddresses) {
	let region = g.local_region || "ru";
	let mode = g.routing_mode || "bypass-local";
	// local_region "other": нет geo-категории региона (geosite:other/geoip:other невалидны,
	// xray -test падает) -> geo-правила региона опускаются; сплит задаётся custom-списками,
	// private всегда direct, судьба «остального» — по routing_mode.
	let other = (region == "other");
	let rules = [];
	// Only LAN interception receives corporate overrides. Bootstrap and diagnostic
	// inbounds must retain independent routing even for the same destination IP.
	let normalized = normalizeRules(corporate == null ? [] : corporate, localAddresses);
	if (length(normalized.errors)) die("invalid corporate rules");
	for (let rule in orderedRules(normalized.rules)) {
		let field = { type: "field", inboundTag: ["tproxy-in"],
			ip: [rule.address + "/32"], network: "tcp,udp",
			outboundTag: rule.enabled ? "proxy" : "direct" };
		if (rule.port != "") field.port = rule.port;
		push(rules, field);
	}

	// Пользовательские исключения действуют во всех режимах, ПЕРЕД пресетом режима.
	// Должны идти ДО ipv6-block: явный whitelist (в т.ч. IPv6) перекрывает блок ::/0.
	// Only user traffic receives these overrides. Xray-generated resolver traffic
	// must still reach the bootstrap DNS directly even if it is in custom_proxy.
	for (let r in customRules(g)) {
		r.inboundTag = ["tproxy-in", "socks-test"];
		push(rules, r);
	}

	// direct_dns-резолвер жёстко в direct: bootstrap туннеля резолвит домен сервера через него,
	// и этот резолв НЕ должен уходить в ещё не поднятый туннель (не полагаемся на geoip:ru — geoip.dat
	// может быть не загружен на свежей установке).
	if (directDns != null && directDns != "" && isIpLike(directDns))
		push(rules, { type: "field", ip: [directDns], outboundTag: "direct" });

	// Отсутствие опции = блок ВКЛЮЧЁН: дефолтный конфиг её содержит, и пропасть она может только
	// одним способом — LuCI стёр её как совпавшую с default. Читать это как «человек выключил»
	// значит снимать защиту от утечки по факту чужой особенности формы.
	if (isTrueByDefault(g.ipv6_block))
		push(rules, { type: "field", ip: ["::/0"], outboundTag: "block" });

	for (let r in modeRules(mode, region, other))
		push(rules, r);

	return { domainStrategy: "IPIfNonMatch", rules: rules };
}

export { buildRouting, geositeRegion };
