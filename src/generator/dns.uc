// DNS-секция xray. Отдельный файл, потому что тут своя развилка (split/doh) и своё
// bootstrap-правило, которое обязано пережить любые изменения правил маршрутизации.

import { isTrueByDefault, isIpLike } from "../lib/val.uc";
import { geositeRegion } from "./routing.uc";
import { DEFAULT_DOH, validMainDoh } from "./doh-backup.uc";
import { DIRECT_DNS_DEFAULT, DIRECT_DNS_TIMEOUT, directDnsEnabled } from "./direct-dns.uc";

const DOH_PRIMARY_TAG = "doh-primary";
const DOH_BACKUP_TAG = "doh-backup";
const GOOGLE_DOH = "https://8.8.8.8/dns-query";
const DIRECT_PRIMARY_TAG = "dns-direct-primary";
const DIRECT_RESERVE_TAG = "dns-direct-reserve";

// Xray v26.10.31 app/dns/config.go: localTLDsAndDotlessDomainsRules.
const XRAY_LOCAL_DOMAINS = [
	"regexp:^[^.]+$", "domain:local", "domain:localdomain", "domain:localhost", "domain:lan",
	"domain:home.arpa", "domain:example", "domain:invalid", "domain:test",
];
const XRAY_ADDRESS_SPACE = " \t\r\n\f\x0b\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006" +
	"\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000";

function mayUseLocalDns(address) {
	if (type(address) != "string") return false;
	// Xray expands env: in the engine process; the generator cannot assume that environment.
	if (substr(address, 0, 4) == "env:") return true;
	if (substr(address, 0, 1) == "[" && substr(address, -1) == "]")
		address = substr(address, 1, length(address) - 2);
	// ParseAddress trims whitespace; URL.String() drops an empty fragment.
	let host = lc(trim(address, XRAY_ADDRESS_SPACE));
	return host == "localhost" || host == "localhost#";
}

// Split-DNS: локальный регион резолвится напрямую, остальное — через DoH в туннеле.
// Домен самого VPN-сервера всегда резолвится напрямую (full:<домен>), иначе bootstrap-дедлок:
// поднять туннель -> нужен IP сервера -> его резолв ушёл бы в ещё не поднятый туннель.
function directDomainsFor(dns, region, server) {
	let serverDomain = (server != null && server.address != null && !isIpLike(server.address))
		? server.address : null;
	let directDomains = [];
	// In doh mode only the server name is a Direct DNS exception; split also keeps local domains.
	if (dns.mode != "doh") {
		push(directDomains, "geosite:private");
		// region "other" has no geosite category; custom lists handle the regional split.
		if (region != "other") push(directDomains, "geosite:" + geositeRegion(region));
	}
	if (serverDomain != null)
		unshift(directDomains, "full:" + serverDomain);
	return directDomains;
}

function buildDns(dns, region, ipv6Blocked, server, backup) {
	let queryStrategy = isTrueByDefault(ipv6Blocked) ? "UseIPv4" : "UseIP";
	let directDns = dns.direct_dns || DIRECT_DNS_DEFAULT;
	let doh = dns.doh_url || DEFAULT_DOH;
	let directDomains = directDomainsFor(dns, region, server);
	if (directDnsEnabled(dns)) {
		let servers = [];
		if (length(directDomains)) {
			let direct = { address: directDns, domains: directDomains, skipFallback: true, timeoutMs: DIRECT_DNS_TIMEOUT };
			push(servers, { ...direct, tag: DIRECT_PRIMARY_TAG });
			push(servers, { ...direct, tag: DIRECT_RESERVE_TAG, address: dns.direct_dns_backup, finalQuery: true });
		}
		push(servers, { address: doh, tag: DOH_PRIMARY_TAG, timeoutMs: 4000 });
		if (backup) push(servers, { address: GOOGLE_DOH, tag: DOH_BACKUP_TAG, timeoutMs: 4000 });
		return { servers, queryStrategy };
	}

	let servers = [];
	if (length(directDomains))
		push(servers, { address: directDns, domains: directDomains, skipFallback: true });
	if (backup) {
		if (!validMainDoh(doh)) die("invalid_doh_backup_url");
		// finalQuery stops before global fallback, including for domains that
		// Xray implicitly adds to an instantiated localhost client.
		if (length(directDomains)) {
			let restricted = mayUseLocalDns(directDns) ? [...XRAY_LOCAL_DOMAINS, ...directDomains] : directDomains;
			push(servers, { address: doh, tag: DOH_PRIMARY_TAG, timeoutMs: 4000,
				domains: restricted, skipFallback: true, finalQuery: true });
		}
		push(servers, { address: doh, tag: DOH_PRIMARY_TAG, timeoutMs: 4000 });
		push(servers, { address: GOOGLE_DOH, tag: DOH_BACKUP_TAG, timeoutMs: 4000 });
	} else {
		push(servers, doh);
	}
	return { servers: servers, queryStrategy: queryStrategy };
}

export { buildDns, GOOGLE_DOH, DOH_PRIMARY_TAG, DOH_BACKUP_TAG, DIRECT_PRIMARY_TAG, DIRECT_RESERVE_TAG };
