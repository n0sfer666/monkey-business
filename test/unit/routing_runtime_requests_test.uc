import { test, assertEq, run } from '../harness.uc';
import { readfile, unlink } from 'fs';
import { routingRuntime } from '../../src/runtime/routing-v2.uc';
import { privateDirectory, atomicPrivate, privateJson } from '../../src/runtime/private-store.uc';
import { applyRouting } from '../../src/lib/routing-transaction.uc';
import { routingValidate } from '../../src/rpcd/routing-v2.uc';
import { runBounded, shq } from '../../src/runtime/shell.uc';
let dir = '/tmp/mb-runtime', paths = ['routing-requests.json', 'routing-error.json', 'corporate-transition.json'], saved = {};
privateDirectory(dir);
for (let path in paths) { saved[path] = readfile(dir + '/' + path); unlink(dir + '/' + path); }
let fail = false, rt = routingRuntime({ runCapture: function() { return { ok: !fail }; } }, null, null, null);
test('production request cache upserts compensated result instead of resurrecting success', function() {
 rt.recordRequest('same-request', 'body', { ok: true, revision: 'cancelled' });
 rt.recordRequest('same-request', 'body', { error: 'apply_failed' });
 assertEq(length(privateJson(dir + '/routing-requests.json', 4194304)), 1);
 assertEq(rt.requestResult('same-request').result.error, 'apply_failed');
 rt.recordRequest('another-request', 'body', { ok: true });
 assertEq(rt.requestResult('same-request').result.error, 'apply_failed');
});
test('successful rollback barrier release clears its failure marker', function() {
 fail = true;
 assertEq(rt.finishRouting({ enabled: true }), 'transition_release_failed');
 assertEq(privateJson(dir + '/routing-error.json', 4096).error, 'rollback_failed');
 fail = false;
 assertEq(rt.finishRouting({ enabled: true }), null);
 assertEq(privateJson(dir + '/routing-error.json', 4096), null);
});
test('missing dig blocks new and changed hostname rules before any routing mutation', function() {
	let haveDig = false, calls = 0;
	let shell = { shq, runBounded: function(cmd, limit) {
		calls++;
		let path = haveDig ? 'PATH=/dev/null; dig() { exit 1; }; ' : 'PATH=/dev/null; ';
		return runBounded(path + cmd, limit);
	} };
	let dnsRuntime = routingRuntime(shell, null, null, null);
	let saved = { id: 'gateway', name: 'Office gateway', address: 'office.example',
		port: '443', enabled: 0, requires_udp: 1 };
	let literal = { ...saved, id: 'literal', address: '8.8.8.8' };
	let before = { revision: 'old', enabled: false, candidate: {
		mode: 'bypass-local', region: 'ru', direct: '', proxy: '', corporate_rules: [saved]
	} };
	let ctx = { ...dnsRuntime,
		routingStored: function() { return before; },
		routingSnapshot: function() { return before; },
		requestResult: function() { return null; },
		requestBody: null,
		lockMutation: function() { die('missing dig reached the mutation lock'); }
	};
	let issue = { id: saved.id, field: 'address', code: 'dns_tool_missing' };
	for (let rule in [{ ...saved, id: 'new' }, { ...saved, address: 'changed.example' },
		{ ...saved, name: 'New name' }, { ...saved, port: '444' },
		{ ...saved, enabled: 1 }, { ...saved, requires_udp: 0 }]) {
		let candidate = { ...before.candidate, corporate_rules: [rule] };
		let items = [{ ...issue, id: rule.id }];
		assertEq(routingValidate(ctx, { candidate, rule_id: rule.id }),
			{ api_version: 2, valid: false, items });
		assertEq(applyRouting(ctx, { expected_revision: before.revision,
			request_id: 'missing_dig_validation', candidate }), { error: 'invalid_candidate', items });
	}
	calls = 0;
	for (let rules in [[], [saved], [literal], [saved, literal]]) {
		let candidate = { ...before.candidate, mode: 'global', corporate_rules: rules };
		assertEq(dnsRuntime.prepareRouting(candidate, before).error, null);
	}
	assertEq(calls, 0);

	haveDig = true;
	let candidate = { ...before.candidate, corporate_rules: [{ ...saved, enabled: 1 }] };
	assertEq(routingValidate(ctx, { candidate, rule_id: saved.id }).valid, true);
	assertEq(dnsRuntime.prepareRouting(candidate, before).error, null);
	assertEq(calls, 2);
});
let rc = run();
for (let path in paths) { if (saved[path] == null) unlink(dir + '/' + path); else atomicPrivate(dir + '/' + path, saved[path]); }
exit(rc);
