// Firewall options follow the applied snapshot, including during routing-only reloads.
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { isTrue } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/val.uc';
import { DIRECT_DNS_PORT, directDnsEnabled } from '/usr/share/rpcd/ucode/lib/monkey-business/generator/direct-dns.uc';
import { privateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
let key = ARGV[0], fallback = ARGV[1] || '';
if (index(['routing_mode', 'local_region', 'custom_proxy', 'lan_iface', 'tproxy_port', 'kill_switch', 'dns_port'], key) < 0) exit(1);
let applied = loadApplied();
if (applied == null) exit(1);
let startup = privateJson('/tmp/mb-runtime/startup.json', 6291456), config = startup?.next_config ?? applied.config;
if (key == 'dns_port') {
	print(isTrue(config.dns_transparent) && directDnsEnabled(config.dns) ? DIRECT_DNS_PORT : fallback);
	exit(0);
}
let value = config.global[key];
print(value != null && value != '' ? value : fallback);
