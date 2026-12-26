import { test, assertEq, assertThrows, run } from '../harness.uc';
import { generate, generateProbe } from '../../src/generator/xray.uc';

import { parse } from '../../src/parser/subscription.uc';
import { readfile } from 'fs';
const SERVER = parse(readfile('test/fixtures/sub_urilist.txt')).servers[0];
const WILD = { id: 'wild', name: 'wild', address: '8.8.8.8', enabled: 1, port: '' };
const EXACT = { id: 'exact', name: 'exact', address: 'rdp.example', enabled: 0, port: '3389' };

test('probe cannot escape via direct_dns destination exception', function() {
	let out = generateProbe({ server: SERVER, dns: { direct_dns: '8.8.8.8' } });
	assertEq(out.routing.rules[0].inboundTag, ['probe']);
	assertEq(out.routing.rules[0].outboundTag, 'proxy');
	assertEq(out.routing.rules[1].ip, ['8.8.8.8']);
});

test('corporate ingress always uses the VPN and exact direct DNS leaves other lookups untouched', function() {
	for (let mode in ['global', 'bypass-local', 'gfwlist']) {
		let out = generate({ server: SERVER, corporate_rules: [WILD, EXACT],
			global: { routing_mode: mode, custom_direct: '8.8.8.8', tproxy_port: 12346 },
			dns: { direct_dns: '8.8.8.8' }, dns_transparent: true });
		assertEq(out.routing.rules[0].inboundTag, ['dns-in']);
		assertEq(out.routing.rules[1], { type: 'field', inboundTag: ['corporate-in'], outboundTag: 'proxy' });
		assertEq(out.routing.rules[2].inboundTag, ['tproxy-in', 'socks-test']);
		let inbound = filter(out.inbounds, function(i) { return i.tag == 'corporate-in'; })[0];
		assertEq([inbound.listen, inbound.port], ['127.0.0.1', 12347]);
		let dns = filter(out.outbounds, function(o) { return o.tag == 'dns-out'; })[0];
		assertEq(dns.settings.rules[0].domain, ['full:rdp.example']);
		assertEq(out.dns.servers[0].address, '8.8.8.8');
	}
});

test('generator rejects invalid off rules and local interface addresses', function() {
	assertThrows(function() { generate({ server: SERVER,
		corporate_rules: [{ id: 'bad', name: 'bad', address: '127.0.0.1', enabled: 0 }] }); });
	assertThrows(function() { generate({ server: SERVER,
		corporate_rules: [WILD], local_addresses: ['8.8.8.8'] }); });
});

exit(run());
