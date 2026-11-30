// Exercise the same generator/apply entrypoint and applied fence as rpcd.
import * as uci from 'uci';
import { readfile } from 'fs';
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { applyRuntime } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/apply.uc';
import { generateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/generator/xray.uc';
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { listenerOwner } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/engine-listener.uc';
import { nonce, privateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { storeServers } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/uci.uc';

const mode = ARGV[0], applied = loadApplied();
if (mode == 'vpn-pid') {
	let owner = listenerOwner('/sys/fs/cgroup/monkey-business-engines/live', 11800);
	if (owner == null) exit(1);
	print(owner.pid);
	exit(0);
}
if (mode == 'dns-pid') {
	let reply = sh.runCapture('ubus call service list ' + sh.shq(sprintf('%J', { name: 'monkey-business-dns' })));
	if (!reply.ok) exit(1);
	let entry = json(reply.out)['monkey-business-dns']?.instances?.resolver;
	if (entry?.running !== true || int(entry.pid) <= 1) exit(1);
	print(entry.pid);
	exit(0);
}
if (mode == 'fence') {
	print(sprintf('%J', [applied.generation, applied.epoch, privateJson('/tmp/mb-runtime/intent.json', 4096)]));
	exit(0);
}

const configName = 'monkey-business';
let config = {
	global: { enabled: '1', routing_mode: 'bypass-local', local_region: 'ru', lan_iface: 'mb-dns-lan',
		ipv6_block: '0', kill_switch: '1', tproxy_port: '12345', custom_direct: 'regexp:^custom[0-9]+\\.fixture\\.test$' },
	server: { tag: 'dns-fixture', source: 'manual', protocol: 'vless', address: 'bootstrap.fixture.test', port: 14080,
		uuid: '11111111-2222-3333-4444-555555555555', encryption: 'none', security: 'none', transport: { type: 'tcp' } },
	dns: { mode: 'split', direct_dns: '198.18.0.2', doh_url: 'https://198.18.0.5:18445/dns-query' },
	dns_transparent: true,
	health: { port: 11800, credentials: { user: nonce(), pass: nonce() } },
	corporate_rules: [{ id: 'corp_dns', name: 'Synthetic DNS exception', address: '8.8.4.4', port: '53',
		enabled: true, requires_udp: false }]
};
if (index(['legacy', 'split', 'doh', 'bootstrap', 'collision', 'configured-collision', 'rollback'], mode) < 0) die('unknown profile ' + mode);
if (mode != 'legacy') {
	config.dns.direct_dns_backup = '198.18.0.3';
	config.dns.doh_url = 'https://doh.fixture.test:18445/dns-query';
	config.dns.doh_backup = '1';
}
if (mode == 'doh' || mode == 'rollback') config.dns.mode = 'doh';
if (mode == 'bootstrap') config.server.address = 'next-bootstrap.fixture.test';
if (mode == 'rollback') config.global.tproxy_port = '12349';
if (mode == 'configured-collision') config.global.tproxy_port = '5301';

let c = uci.cursor();
function writeSection(name, kind, fields) {
	c.set(configName, name, kind);
	for (let key in keys(fields)) c.set(configName, name, key, '' + fields[key]);
}
if (applied == null) {
	writeSection('global', 'global', { ...config.global, enabled: '0' });
	writeSection('corp_dns', 'corporate_tunnel', { name: config.corporate_rules[0].name,
		address: '8.8.4.4', port: '53', enabled: '1', requires_udp: '0' });
	if (c.commit(configName) !== true) die('fixture initial UCI commit failed');
}
let path = '/etc/monkey-business/xray.json', before = readfile(path);
let error = applyRuntime(sh).applyConfig(generateJson(config), applied == null, config, null, { json: null });
let expectedErrors = {
	'configured-collision': ['direct_dns_port_conflict'],
	collision: ['direct_dns_port_conflict', 'direct_dns_not_ready'],
	rollback: ['runtime_not_ready', 'runtime_reload_failed']
};
if (expectedErrors[mode] != null) {
	if (index(expectedErrors[mode], error) < 0) die('unexpected result for ' + mode + ': ' + error);
	if (before != readfile(path) || sprintf('%J', applied.config) != sprintf('%J', loadApplied()?.config))
		die('failed Apply did not preserve the previous installed config and applied profile');
	print(sprintf('PASS failed Apply preserves predecessor phase=%s error=%s\n', mode, error));
	exit(0);
}
if (error != null) die('real Apply ' + mode + ': ' + error);
// Mirror the successful UCI commit for the later real rpcd retry and boot reconcile.
c.set(configName, 'global', 'enabled', '1');
c.delete(configName, 'dns');
writeSection('dns', 'dns', config.dns);
writeSection('availability', 'availability', {
	target1_url: 'https://doh.fixture.test:18445/health', target1_status: '204',
	target2_url: 'https://backup.fixture.test/health', target2_status: '204'
});
if (!storeServers(c, [config.server])) die('fixture UCI commit failed');
print('PASS real Apply ' + mode + '\n');