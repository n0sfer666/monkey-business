// Run only in the disposable native guest with the apply-lan test namespaces.
import * as uci from 'uci';
import * as socket from 'socket';
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { applyRuntime } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/apply.uc';
import { corporateRuntime } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate.uc';
import { monotonic, routingRuntime } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/routing-v2.uc';
import { routingValidate } from '/usr/share/rpcd/ucode/lib/monkey-business/rpcd/routing-v2.uc';
import { applyRouting } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/routing-transaction.uc';
import { generateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/generator/xray.uc';
import { loadApplied } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/applied.uc';
import { acquireMutation } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/mutation.uc';
import { listenerOwner } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/engine-listener.uc';
import { atomicPrivate, nonce } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { spawnOwned, stopOwned, finished } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/owned-process.uc';

const RUN = '/tmp/mb-runtime', GROUP = '/sys/fs/cgroup/monkey-business-engines/live';
const NS = 'ip netns exec mb-apply-client ', RESOLVER = '10.19.1.2';
const NAME = 'rdp.example', CONTROL = RUN + '/corporate-fixture-mode';
let children = [];
function check(ok, message) { if (!ok) die(message); }
function execute(command) {
	let result = sh.runCapture('timeout 6 ' + command + ' 2>&1');
	check(result.ok, command + ': ' + result.out);
	return result.out;
}
function spawn(path, namespace) {
	let command = namespace ? ['ip', 'netns', 'exec', namespace, 'ucode', path] : ['ucode', path];
	let child = spawnOwned(command, RUN, 120);
	check(child.handle != null, 'could not start ' + path);
	push(children, child);
	return child;
}
function until(fn, message) {
	let end = monotonic() + 12;
	while (monotonic() < end) {
		if (fn()) return;
		socket.poll(100);
	}
	die(message);
}
function dig(name, type, args) {
	return execute(NS + 'dig -r @9.9.9.9 ' + name + '. ' + type +
		' +time=1 +tries=1 ' + (args || '+noall +answer'));
}
function direct(ip) {
	return execute(NS + 'curl --disable --noproxy "*" -fsS --max-time 2 http://' + ip + ':18081/');
}
function mode(value) { check(atomicPrivate(CONTROL, value), 'test DNS mode write failed'); }
function owner() { return listenerOwner(GROUP, 11800); }
function fresh() { return uci.cursor('/etc/config', RUN + '/uci'); }
function rule(id, address, port, enabled) {
	return { id, name: id, address, port, enabled, requires_udp: 0 };
}

let c = fresh(), app = applyRuntime(sh), corp = corporateRuntime(sh);
let rt = routingRuntime(sh, fresh, app, function() { return owner() != null; });
let failure = null;
try {
	mode('initial');
	spawn('/tmp/mb-native/test/native/corporate-domain-dns.uc', 'mb-apply-client');
	until(function() {
		return sh.runCapture('timeout 2 dig -r @' + RESOLVER + ' rdp.example. A +short +time=1 +tries=1').ok;
	}, 'synthetic system DNS did not start');
	let config = loadApplied().config;
	config.global.routing_mode = 'global'; config.global.kill_switch = '1';
	config.dns = { mode: 'doh', direct_dns: RESOLVER, doh_url: RESOLVER };
	config.dns_transparent = true;
	config.corporate_rules = [];
	check(app.applyConfig(generateJson(config), true, config, null, { json: null }) == null, 'test VPN could not start');
	c.set('monkey-business', 'global', 'enabled', '1'); check(c.commit('monkey-business'), 'test UCI enable failed');

	let before = rt.routingSnapshot(), candidate = before.candidate;
	candidate.mode = 'gfwlist';
	candidate.corporate_rules = [rule('rdp', ' RDP.Example. ', '18081', 0),
		rule('proxy_case', 'proxy.example', '18444', 1), rule('bulk', 'bulk.example', '443', 0),
		rule('literal_backup', '8.8.8.8', '18081', 1)];
	let valid = routingValidate(rt, { candidate, rule_id: 'rdp' });
	check(valid.valid && valid.candidate.corporate_rules[0].address == NAME, 'real DNS Done validation failed: ' + sprintf('%J', valid));
	let result = applyRouting(rt, { expected_revision: before.revision, request_id: nonce(), candidate });
	check(result.ok, 'real DNS Apply failed: ' + sprintf('%J', result));
	let applied = rt.routingSnapshot();
	check(applied.candidate.corporate_rules[0].address == NAME, 'DNS name was not stored as a name');
	let policy = corp.read();
	let cached = policy.dns[NAME];
	check(cached.stale_until - cached.expires == 300 && length(cached.addresses) == 2, 'initial DNS lease is wrong');
	policy.policies.proxy_case.route = 'proxy';
	policy.policies.literal_backup.route = 'proxy';
	check(corp.install(policy.rules, policy.policies, policy.revision, policy.dns) == null, 'could not set healthy proxy policy');
	let prior = sprintf('%J', owner());
	let dnsd = spawn('/usr/share/monkey-business/corporate-dns-daemon.uc');
	let answers = dig(NAME, 'A');
	check(match(answers, /\s0\s+IN\s+A\s+8\.8\.8\.8/) != null && index(answers, '8.8.8.9') >= 0, 'direct DNS failed or TTL changed: ' + answers);
	check(trim(dig(NAME, 'AAAA')) == '', 'direct hostname unexpectedly returned IPv6');
	check(index(dig('unrelated.example', 'A'), '192.0.2.42') >= 0, 'unrelated DNS changed');
	let small = dig('bulk.example', 'A', '+noedns +ignore +comments +noall +answer +comments');
	check(match(small, /flags:[^;]*\btc\b/) != null && index(small, '9.9.7.') < 0, 'UDP sent a partial large set');
	let large = dig('bulk.example', 'A', '+tcp +noedns +short');
	check(length(split(trim(large), '\n')) == 40, 'TCP DNS did not return all 40 answers');
	check(direct('8.8.8.8') == 'direct' && direct('8.8.8.9') == 'direct', 'direct TCP hit the wrong outbound');
	let udp = execute(NS + 'ucode -e ' + sh.shq(`import * as s from 'socket';
		let sock = s.create(s.AF_INET, s.SOCK_DGRAM, 0);
		if (!sock.connect({ address: '8.8.8.8', port: 18444 })) exit(1);
		sock.send('via-vpn');
		if (!length(s.poll(2000, [sock, s.POLLIN]))) exit(2);
		print(sock.recv(64));`));
	check(udp == 'via-vpn', 'corporate UDP did not reach the synthetic VPN');
	print('PASS: domain direct TCP, corporate VPN UDP, DNS TTL zero, no AAAA, unrelated DNS and large TCP fallback\n');

	// Expire the temporary override without running the refresher. nft must
	// expose the static VPN rule itself, not let the packet take general routing.
	let shortLease = { ...policy.dns, [NAME]: { ...cached, stale_until: monotonic() + 1 } };
	check(corp.install(policy.rules, policy.policies, policy.revision, shortLease) == null, 'could not shorten test override');
	socket.poll(1200);
	let backup = execute(NS + 'curl --disable --noproxy "*" -fsS --max-time 2 -o /dev/null -w "%{http_code}" http://8.8.8.8:18081/');
	check(backup == '204' && trim(dig(NAME, 'A')) == '', 'expired direct override did not expose the literal VPN route');
	check(corp.install(policy.rules, policy.policies, policy.revision, policy.dns) == null, 'could not restore test lease');
	print('PASS: kernel expiry immediately exposes the shadowed IP rule without a refresh\n');

	check(stopOwned(dnsd), 'cannot stop test DNS gate');
	pop(children);
	let lost = sh.runCapture('timeout 3 ' + NS + 'dig -r @9.9.9.9 rdp.example. A +time=1 +tries=1 +short');
	check(index(lost.out, '8.8.8.') < 0, 'direct DNS fell back when its backend was stopped');
	spawn('/usr/share/monkey-business/corporate-dns-daemon.uc');
	mode('rotate');
	spawn('/usr/share/monkey-business/corporate-refresh-daemon.uc');
	until(function() { return length(corp.read()?.dns?.[NAME]?.addresses) == 1; }, 'rotation did not publish');
	answers = dig(NAME, 'A');
	check(index(answers, '8.8.8.8') < 0 && index(answers, '8.8.8.9') >= 0 && direct('8.8.8.9') == 'direct', 'rotation did not follow installed kernel policy');
	check(sprintf('%J', owner()) == prior, 'DNS refresh restarted Xray');

	mode('missing');
	until(function() { return corp.read()?.dns?.[NAME]?.error == 'dns_nxdomain'; }, 'DNS failure was not published');
	check(index(dig(NAME, 'A'), '8.8.8.9') >= 0, 'DNS failure removed last good address before grace');
	let invalid = rt.routingSnapshot(), next = invalid.candidate;
	push(next.corporate_rules, rule('bad', 'missing.example', '3389', 0));
	let refused = applyRouting(rt, { expected_revision: invalid.revision, request_id: nonce(), candidate: next });
	check(refused.error == 'invalid_candidate' && refused.items[0].code == 'dns_nxdomain' &&
		rt.routingSnapshot().revision == invalid.revision, 'failed DNS Apply changed saved rules');
	let lock = acquireMutation();
	check(lock != null, 'fixture could not claim the mutation lock');
	try {
		let state = corp.read();
		// Advance the production expiry path without waiting five wall-clock minutes.
		state.dns[NAME].stale_until = monotonic() + 1;
		state.dns[NAME].retry_at = state.dns[NAME].stale_until;
		check(corp.install(state.rules, state.policies, state.revision, state.dns) == null, 'fixture could not mark approaching expiry');
	} catch (e) {
		lock.close();
		die(e);
	}
	lock.close();
	until(function() { return !length(corp.read()?.dns?.[NAME]?.addresses); }, 'stale entry did not expire');
	check(trim(dig(NAME, 'A')) == '', 'expired DNS route still returned A');
	mode('initial');
	until(function() { return length(corp.read()?.dns?.[NAME]?.addresses) == 2; }, 'DNS did not recover');
	check(sprintf('%J', owner()) == prior, 'recovery restarted Xray');
	for (let child in children) check(!finished(child), 'DNS helper stopped unexpectedly');
	print('PASS: DNS no-fallback, rotation, failed Apply, stale expiry and recovery without restarting Xray\n');
} catch (e) { failure = e; }
for (let child in children) stopOwned(child);
sh.runCapture('timeout 10 /etc/init.d/monkey-business stop');
if (failure != null) die(failure);
