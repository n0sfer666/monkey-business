import { test, assert, assertEq, run } from '../harness.uc';
import { MAX_LINE, makeClassifier } from '../../src/runtime/incident-log.uc';
import { incidentLimit } from '../../src/runtime/incident-limit.uc';

const TIME = 'Thu Nov 26 20:11:00 2026 ';
function sample(classifier, source) { return classifier(TIME + source, 200); }

test('SD-2: system severity, cron exception, known and unknown failures', function() {
	let classify = makeClassifier(function() {});
	assertEq(sample(classify, 'cron.err crond[123]: USER root pid 412 cmd SECRET=secret /bin/job'), null);
	assertEq(sample(classify, 'cron.err crond[123]: cannot open SECRET').component, 'cron');
	let unknown = sample(classify, 'local7.alert SECRET-TAG[999]: SECRET=value https://hidden.invalid');
	assertEq(unknown, { component: 'unknown', event: 'system_error', facility: 'local7', time: '2026-11-26T20:11:00', severity: 'alert' });
	assertEq(unknown.uptime, null);
	let oom = sample(classify, 'kern.crit kernel: [   18.012345] Out of memory: Killed process 1234 (SECRET)');
	assertEq([oom.component, oom.reason, oom.uptime], ['memory', 'oom', 18.012345]);
	assertEq(sample(classify, 'kern.err kernel: EXT4-fs (mmcblk0p2): Remounting filesystem read-only').reason, 'ext4_read_only');
	assertEq(sample(classify, 'daemon.warning mb-incident-log: storage unavailable'), null);
	assertEq(sample(classify, 'daemon.err xray[991]: from 192.0.2.9 accepted tcp:hidden.invalid:443'), null);
	let oversized = '';
	while (length(oversized) <= MAX_LINE) oversized += '0123456789abcdef';
	assertEq(sample(classify, 'daemon.err xray[991]: ' + oversized), null);
});

test('SD-2: Xray DNS role and instance require known evidence, otherwise unknown', function() {
	let classify = makeClassifier(function(pid, endpoint) {
		if (pid != 7366) return null;
		if (endpoint == 'https://1.1.1.1/dns-query') return 'primary';
		if (endpoint == 'https://8.8.8.8/dns-query') return 'backup';
	});
	let start = sample(classify, 'daemon.info engine-run.sh[7366]: [Warning] core: Xray 26.10.31 started');
	assertEq([start.event, start.instance], ['started', 7366]);
	let failure = sample(classify, 'daemon.info engine-run.sh[7366]: 2026/11/26 20:11:00 [Error] app/dns: failed to retrieve response for secret.invalid > Post "https://1.1.1.1/dns-query": context deadline exceeded');
	assertEq([failure.component, failure.event, failure.reason, failure.role, failure.instance, failure.severity, failure.syslog_severity],
		['xray', 'dns_failure', 'timeout', 'primary', 7366, 'err', 'info']);
	assert(index(sprintf('%J', failure), 'secret.invalid') < 0);
	assert(index(sprintf('%J', failure), '1.1.1.1') < 0);
	failure = sample(classify, 'daemon.info engine-run.sh[7366]: [Error] app/dns: failed to retrieve response > Post "https://8.8.8.8/dns-query": connection reset');
	assertEq([failure.reason, failure.role], ['transfer_failure', 'backup']);
	failure = sample(classify, 'daemon.info engine-run.sh[8965]: [Error] [123] app/dns: failed to retrieve response > Post "https://8.8.8.8/dns-query": connection reset');
	assertEq([failure.instance, failure.role], [8965, 'unknown']);
});

test('SD-2: allowlisted producer events never persist unexpected fields', function() {
	let classify = makeClassifier(function() {});
	let rpc = sample(classify, 'daemon.err mb-incident: v1 18.25 rpc server_connect rollback_failed');
	assertEq([rpc.method, rpc.code, rpc.uptime], ['server_connect', 'rollback_failed', 18.25]);
	let invalid = sample(classify, 'daemon.err mb-incident: v1 18.25 rpc server_connect secret_argument');
	assertEq(invalid.event, 'system_error');
	assert(index(sprintf('%J', invalid), 'secret_argument') < 0);
	let health = sample(classify, 'daemon.warning mb-incident: v1 18 health udp up down udp_probe_failed');
	assertEq([health.component, health.source, health.previous, health.current, health.reason], ['observer', 'udp', 'up', 'down', 'udp_probe_failed']);
	let context = sample(classify, 'daemon.warning mb-incident: v1 18.5 health_context_changed 14.21');
	assertEq([context.source, context.previous, context.current, context.reason, context.uptime, context.invalidated_measurement],
		['freshness', 'fresh', 'stale', 'context_changed', 18.5, 14.21]);
	assertEq(sample(classify, 'daemon.warning mb-incident: v1 18.5 health_context_changed secret'), null);
	let recovery = sample(classify, 'daemon.info mb-incident: v1 19 recovery 3 skipped context_changed');
	assertEq([recovery.component, recovery.step, recovery.event, recovery.reason], ['recovery', '3', 'skipped', 'context_changed']);
	let link = sample(classify, "daemon.notice netifd: Network device 'eth0' link is down");
	assertEq([link.source, link.previous, link.current], ['eth0', 'unknown', 'down']);
	assertEq(sample(classify, "daemon.notice netifd: Network device 'eth0' link is down"), null);
	link = sample(classify, "daemon.notice netifd: Network device 'eth0' link is up");
	assertEq([link.previous, link.current], ['down', 'up']);
});

test('SD-3: elapsed repeats and transition flaps summarize without further input', function() {
	let rows = [], limit = incidentLimit(function(row) { push(rows, row); }, function() { return { event: 'rate_limit' }; });
	for (let i = 0; i < 8; i++) limit.add({ component: 'xray', event: 'dns_failure', role: 'primary' }, i);
	for (let i = 0; i < 7; i++) limit.add({ component: 'network', event: 'carrier', source: 'eth0',
		previous: i % 2 ? 'down' : 'up', current: i % 2 ? 'up' : 'down' }, i + 10);
	assertEq(length(rows), 3);
	limit.tick(59);
	assertEq(length(rows), 3);
	limit.tick(60);
	assertEq([rows[3].summary, rows[3].count], [true, 7]);
	limit.tick(70);
	assertEq([rows[4].count, rows[4].current], [5, 'down']);
});

test('SD-3: rolling total limit reserves a future slot for the overflow summary', function() {
	let rows = [], limit = incidentLimit(function(row) { push(rows, row); }, function() { return { event: 'rate_limit' }; });
	for (let i = 0; i < 36; i++) limit.add({ component: 'xray', event: 'dns_failure', instance: 100 + i }, 10 + i / 100.0);
	assertEq(length(rows), 30);
	limit.tick(69.99);
	assertEq(length(rows), 30);
	limit.tick(70);
	assertEq(length(rows), 31);
	assertEq([rows[30].event, rows[30].count], ['rate_limit', 6]);
	limit.add({ component: 'rpc', event: 'failure' }, 70);
	assertEq(length(rows), 31);
});

test('SD-3: rows from the same boot still count after a collector restart', function() {
	let rows = [], recent = [];
	for (let i = 0; i < 30; i++) push(recent, 50);
	let limit = incidentLimit(function(row) { push(rows, row); }, function() { return { event: 'rate_limit' }; }, recent);
	limit.add({ component: 'rpc', event: 'failure' }, 51);
	assertEq(length(rows), 0);
	limit.tick(110);
	assertEq([rows[0].event, rows[0].count], ['rate_limit', 1]);
});

test('clock era changes discard old counts without refunding the rolling write budget', function() {
	let rows = [], recent = [];
	for (let i = 0; i < 29; i++) push(recent, 1);
	let limit = incidentLimit(function(row) { push(rows, row); },
		function() { return { event: 'rate_limit' }; }, recent);
	let row = { component: 'rpc', event: 'failure' };
	limit.add(row, 2);
	limit.add(row, 3);
	limit.add({ component: 'storage', event: 'fault' }, 3);
	limit.resetGroups();
	limit.add(row, 4);
	assertEq(length(rows), 1);
	limit.tick(61);
	assertEq([rows[1].event, rows[1].count], ['rate_limit', 1]);
	limit.tick(64);
	assertEq(length(rows), 2);
});

exit(run());
