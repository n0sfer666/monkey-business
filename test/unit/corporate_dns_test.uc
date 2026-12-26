import { test, assert, assertEq, run } from '../harness.uc';
import { MAX_DIG_OUTPUT, parseDig, updateDns } from '../../src/lib/corporate-dns.uc';
import { MAX_PACKET, parseQuestion, dnsReply, put16 } from '../../src/lib/corporate-dns-wire.uc';

function dig(status, answers, flags, count) {
	return ';; ->>HEADER<<- opcode: QUERY, status: ' + status + ', id: 12345\n' +
		';; flags: ' + (flags ?? 'qr rd ra') + '; QUERY: 1, ANSWER: ' + (count ?? length(answers)) +
		', AUTHORITY: 0, ADDITIONAL: 1\n\n' +
		';; OPT PSEUDOSECTION:\n; EDNS: version: 0, flags:; udp: 1232\n\n' +
		';; ANSWER SECTION:\n' + join('\n', answers) + '\n\n' +
		';; ADDITIONAL SECTION:\nignored.example. 0 IN A 9.9.9.9\n';
}

const NAME = 'gate.example';

test('dig follows only the linked CNAME/A chain, regardless of order', function() {
	let text = dig('NOERROR', [
		'pool.edge.example.\t120\tIN\tA\t9.9.9.9',
		'ignore.example. 0 IN A 7.7.7.7',
		'gate.EXAMPLE. 65 IN CNAME One.edge.example.',
		'one.edge.example. 90 IN CNAME pool.edge.example.',
		'pool.edge.example. 100 IN A 8.8.8.8',
		'pool.edge.example. 100 IN A 9.9.9.9',
		'pool.edge.example. 120 IN A 10.0.0.1',
		'pool.edge.example. 110 IN A 8.8.4.4'
	]);
	assertEq(parseDig(NAME, text, ['8.8.4.4']), { addresses: ['8.8.8.8', '9.9.9.9'], ttl: 65 });
	assertEq(parseDig(NAME, dig('NOERROR', ['gate.example. 600 IN CNAME edge.example.',
		'edge.example. 0 IN A 8.8.8.8'])), { addresses: ['8.8.8.8'], ttl: 0 });
});

test('dig reports NXDOMAIN, SERVFAIL, NODATA and filtered records distinctly', function() {
	assertEq(parseDig(NAME, dig('NXDOMAIN', [])), { error: 'dns_nxdomain' });
	assertEq(parseDig(NAME, dig('SERVFAIL', [])), { error: 'dns_failed' });
	for (let records in [[], ['unknown.example. 30 IN A 9.9.9.9'], ['gate.example. 30 IN A 192.168.1.3'],
		['gate.example. 20 IN CNAME missing.example.']])
		assertEq(parseDig(NAME, dig('NOERROR', records)), { error: 'dns_no_public_ipv4' });
});

test('dig rejects incomplete, oversized and inconsistent answers instead of truncating', function() {
	let row = 'gate.example. 3 IN A 8.8.8.8';
	for (let text in [dig('NOERROR', [row], 'qr tc rd ra'), dig('NOERROR', [row], null, 2),
		dig('NOERROR', ['gate.example. 3 IN CNAME loop.example.', 'loop.example. 3 IN CNAME gate.example.']),
		dig('NOERROR', [row, 'gate.example. 3 IN CNAME edge.example.']), ''])
		assertEq(parseDig(NAME, text), { error: 'dns_invalid_response' });
	let large = 'x';
	while (length(large) <= MAX_DIG_OUTPUT) large += large;
	assertEq(parseDig(NAME, large), { error: 'dns_too_large' });
	let rows = [];
	for (let i = 1; i <= 65; i++) push(rows, 'gate.example. 5 IN A 8.8.8.' + i);
	assertEq(parseDig(NAME, dig('NOERROR', rows)), { error: 'dns_too_large' });
});

test('DNS results retain stale addresses without extending their hard deadline', function() {
	let fresh = updateDns(null, { addresses: ['8.8.8.8'], ttl: 20 }, 100);
	assertEq(fresh, { addresses: ['8.8.8.8'], expires: 120, stale_until: 420, retry_at: 120, error: null });
	let error = { error: 'dns_nxdomain' };
	let stale = updateDns(fresh, error, 417);
	assertEq(stale, { addresses: ['8.8.8.8'], expires: 120, stale_until: 420, retry_at: 420, error: 'dns_nxdomain' });
	assertEq(updateDns(stale, error, 420), { addresses: [], expires: 120, stale_until: 420, retry_at: 430, error: 'dns_nxdomain' });
	let zero = updateDns(stale, { addresses: ['9.9.9.9'], ttl: 0 }, 421);
	assertEq(zero, { addresses: ['9.9.9.9'], expires: 421, stale_until: 721, retry_at: 422, error: null });
	assertEq(updateDns(null, error, 100).addresses, []);
});

const HEADER = '\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00';
const QNAME = '\x04GaTe\x07Example\x00';
const OPT = '\x00\x00\x29' + put16(1232) + '\x00\x00\x00\x00\x00\x00';
function query(kind, opt) {
	return HEADER + chr(opt ? 1 : 0) + QNAME + '\x00' + chr(kind) + '\x00\x01' + (opt || '');
}

function answerCount(packet) { return ord(packet, 7) | (ord(packet, 6) << 8); }

test('wire preserves transaction and question, emits only live public TTL-zero A', function() {
	let request = parseQuestion(query(1));
	assertEq(request.name, NAME);
	let response = dnsReply(request, [
		{ address: '10.0.0.1', until: 52 }, { address: '8.8.4.4', until: 50 },
		{ address: '1.1.1.1' }, { address: '9.9.9.9', until: '80' },
		{ address: '8.8.8.8', until: 51 }, { address: '8.8.8.8', until: 55 }
	], 50);
	assertEq(response.valid_until, 51);
	assertEq(response.packet, '\x12\x34' + chr(0x85) + '\x00\x00\x01\x00\x01\x00\x00\x00\x00' +
		QNAME + '\x00\x01\x00\x01' + chr(0xc0) + '\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04\x08\x08\x08\x08');
	assertEq(answerCount(dnsReply(request, [], 50).packet), 0);
	assertEq(answerCount(dnsReply(parseQuestion(query(28)), [{ address: '8.8.8.8', until: 51 }], 50).packet), 0);
});

test('wire accepts bounded EDNS and signals overflow with no partial answer', function() {
	let rows = [];
	for (let i = 1; i <= 40; i++) push(rows, { address: '8.8.8.' + i, until: 51 });
	let legacy = dnsReply(parseQuestion(query(1)), rows, 50).packet;
	assert((ord(legacy, 2) & 2) != 0);
	assertEq(answerCount(legacy), 0);
	let edns = dnsReply(parseQuestion(query(1, OPT)), rows, 50).packet;
	assertEq(answerCount(edns), 40);
	assertEq(ord(edns, 11), 1);
	assert(length(edns) <= 1232);
	let tcp = dnsReply(parseQuestion(query(1)), rows, 50, true).packet;
	assertEq(answerCount(tcp), 40);
	assert((ord(tcp, 2) & 2) == 0);
});

test('wire rejects malformed queries, compressed labels, extra questions, and non-A/AAAA types', function() {
	let plain = query(1), large = 'x';
	while (length(large) <= MAX_PACKET) large += large;
	for (let packet in [substr(plain, 0, -1), plain + '\x00', plain + large, query(15),
		substr(plain, 0, 5) + '\x02' + substr(plain, 6), substr(plain, 0, 12) + '\xc0\x0c\x00\x01\x00\x01',
		substr(plain, 0, 12) + '\x04g.at\x07example\x00\x00\x01\x00\x01',
		query(1, substr(OPT, 0, -1) + '\x01')])
		assertEq(parseQuestion(packet), null);
});

exit(run());
