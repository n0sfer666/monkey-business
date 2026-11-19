// Authoritative answers used only by the disposable OpenWrt guest.
import { readfile } from 'fs';
import * as socket from 'socket';
import { parseQuestion, put16 } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/corporate-dns-wire.uc';

const CONTROL = '/tmp/mb-runtime/corporate-fixture-mode';
const OWNER = chr(0xc0) + '\x0c', POOL = '\x04pool\x07example\x00';
function rr(name, kind, ttl, data) {
	return name + put16(kind) + '\x00\x01\x00\x00' + put16(ttl) + put16(length(data)) + data;
}
let udp = socket.create(socket.AF_INET, socket.SOCK_DGRAM, 0);
if (!udp.bind({ address: '0.0.0.0', port: 53 })) die('test resolver bind: ' + udp.error());
while (true) {
	let peer = {};
	let query = parseQuestion(udp.recv(4096, 0, peer));
	if (query == null) continue;
	let state = readfile(CONTROL), answers = [], flags = 0x8180;
	if (query.name == 'rdp.example') {
		if (state == 'missing') flags = 0x8183;
		else if (query.kind == 28) push(answers, rr(OWNER, 28, 30, '\x20\x01\x0d' + chr(0xb8) + '\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01'));
		else {
			push(answers, rr(OWNER, 5, 2, POOL));
			if (state != 'rotate') push(answers, rr(POOL, 1, 7, '\x08\x08\x08\x08'));
			push(answers, rr(POOL, 1, 7, '\x08\x08\x08\x09'));
		}
	} else if (query.name == 'bulk.example' && query.kind == 1) {
		for (let i = 1; i <= 40; i++) push(answers, rr(OWNER, 1, 30, '\x09\x09\x07' + chr(i)));
	} else if (query.name == 'proxy.example' && query.kind == 1) {
		push(answers, rr(OWNER, 1, 30, '\x08\x08\x08\x08'));
	} else if (query.name == 'unrelated.example' && query.kind == 1) {
		push(answers, rr(OWNER, 1, 30, chr(0xc0) + '\x00\x02\x2a'));
	} else flags = 0x8183;
	let response = query.id + put16(flags) + '\x00\x01' + put16(length(answers)) + '\x00\x00\x00\x00' + query.question + join('', answers);
	udp.send(response, 0, peer);
}
