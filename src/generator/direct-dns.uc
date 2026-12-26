import { DEFAULT_DOH, parseDoh, supportsDohBackup, validateDohBackup } from './doh-backup.uc';
import { corporatePort } from './inbounds.uc';

const DIRECT_DNS_PORT = 5301;
const DIRECT_DNS_RELAY = [15354, 15355];
const DIRECT_DNS_TIMEOUT = 800;
const DIRECT_DNS_DEFAULT = '77.88.8.8';

function directDnsEnabled(dns) {
	return dns != null && dns.direct_dns_backup != null && dns.direct_dns_backup !== '';
}

function resolverIP(value) {
	if (type(value) != 'string') return null;
	let bytes = iptoarr(value);
	if (length(bytes) != 4 || arrtoip(bytes) != value || bytes[0] == 0 || bytes[0] == 127 || bytes[0] >= 224)
		return null;
	return value;
}

function validateDnsProfile(dns, readVersion, localAddresses, global) {
	if (!directDnsEnabled(dns)) return validateDohBackup(dns, readVersion);
	let primary = resolverIP(dns.direct_dns || DIRECT_DNS_DEFAULT), reserve = resolverIP(dns.direct_dns_backup);
	if (primary == null || reserve == null || primary == reserve ||
		index(localAddresses || [], primary) >= 0 || index(localAddresses || [], reserve) >= 0)
		return 'invalid_direct_dns_backup';
	if (parseDoh(dns.doh_url || DEFAULT_DOH) == null) return 'invalid_direct_dns_backup_doh_url';
	let reserved = [5300, DIRECT_DNS_PORT, 15353, ...DIRECT_DNS_RELAY];
	if (global != null && (index(reserved, int(global.tproxy_port || 12345)) >= 0 || index(reserved, corporatePort(global)) >= 0))
		return 'direct_dns_port_conflict';
	let version = type(readVersion) == 'function' ? readVersion() : null;
	if (!supportsDohBackup(version)) return 'direct_dns_backup_xray_unsupported';
	return validateDohBackup(dns, () => version);
}

export { DIRECT_DNS_PORT, DIRECT_DNS_RELAY, DIRECT_DNS_TIMEOUT, DIRECT_DNS_DEFAULT, directDnsEnabled, validateDnsProfile };