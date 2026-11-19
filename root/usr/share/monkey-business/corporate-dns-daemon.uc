import { lstat, readfile } from 'fs';
import * as socket from 'socket';
import { MAX_PACKET, uint16, put16, parseQuestion, dnsReply } from '/usr/share/rpcd/ucode/lib/monkey-business/lib/corporate-dns-wire.uc';
import { acquireMutation } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/mutation.uc';
import { privateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';

const ROOT = '/tmp/mb-runtime';
const DNS = { address: '127.0.0.1', port: 15353 };
const SEND = socket.MSG_DONTWAIT | socket.MSG_NOSIGNAL;
const FLAGS = socket.SOCK_NONBLOCK | socket.SOCK_CLOEXEC;
const MAX_CLIENTS = 16, IDLE = 5;

function now() {
	let stamp = match(readfile('/proc/uptime') || '', /^([0-9]+\.[0-9]+) /);
	return stamp != null ? +stamp[1] : null;
}

function reply(sock, query, peer) {
	if (query == null) return false;
	let tcp = peer == null;
	let lock = acquireMutation();
	let sent = false;
	try {
		let entries = null;
		if (lock != null && query.kind == 1 && lstat(ROOT + '/corporate-transition.json') == null &&
			lstat(ROOT + '/startup.json') == null) {
			let state = privateJson(ROOT + '/corporate.json', 1048576);
			if (type(state?.direct_dns) == 'object') entries = state.direct_dns[query.name];
		}
		let response = dnsReply(query, entries, entries != null ? now() : null, tcp);
		if (response.valid_until != null) {
			let sentAt = now();
			if (sentAt == null || sentAt >= response.valid_until) response = dnsReply(query, null, null, tcp);
		}
		let packet = tcp ? put16(length(response.packet)) + response.packet : response.packet;
		sent = sock.send(packet, SEND, peer) == length(packet);
	} catch (e) { warn('corporate DNS reply failed\n'); }
	if (lock != null) lock.close();
	return sent;
}

function readClient(client, stamp) {
	let received = client.sock.recv((client.size ?? 2) - length(client.input), socket.MSG_DONTWAIT);
	if (received == null) return client.sock.error(true) == socket.EAGAIN;
	if (!length(received)) return false;
	client.input += received;
	client.expires = stamp + IDLE;
	if (client.size == null) {
		if (length(client.input) < 2) return true;
		client.size = uint16(client.input, 0);
		client.input = '';
		return client.size >= 17 && client.size <= MAX_PACKET;
	}
	if (length(client.input) < client.size) return true;
	let query = parseQuestion(client.input);
	client.input = '';
	client.size = null;
	// A backpressured/partial write closes this connection. Do not carry a
	// positive answer across lock releases or route deadlines.
	return reply(client.sock, query, null);
}

let udp = socket.create(socket.AF_INET, socket.SOCK_DGRAM | FLAGS, 0);
let tcp = socket.create(socket.AF_INET, socket.SOCK_STREAM | FLAGS, 0);
if (udp == null || !udp.bind(DNS) || tcp == null ||
	!tcp.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1) ||
	!tcp.setopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 65536) ||
	!tcp.bind(DNS) || !tcp.listen(MAX_CLIENTS))
	die('corporate DNS bind failed');

let clients = {};
while (true) {
	let stamp = now();
	if (stamp == null) die('corporate DNS clock unavailable');
	let polls = [[udp, socket.POLLIN], [tcp, socket.POLLIN]];
	for (let id in keys(clients)) {
		let client = clients[id];
		if (client.expires <= stamp) { client.sock.close(); delete clients[id]; }
		else push(polls, [client.sock, socket.POLLIN]);
	}
	for (let event in socket.poll(1000, ...polls) || []) {
		let sock = event[0];
		if (sock == udp) {
			let peer = {};
			let query = parseQuestion(udp.recv(MAX_PACKET + 1, socket.MSG_DONTWAIT, peer));
			reply(udp, query, peer);
		} else if (sock == tcp) {
			let conn = tcp.accept(null, FLAGS);
			if (conn == null) continue;
			if (length(keys(clients)) >= MAX_CLIENTS) conn.close();
			else clients['' + conn.fileno()] = { sock: conn, input: '', expires: stamp + IDLE };
		} else {
			let id = '' + sock.fileno();
			if (!(event[1] & socket.POLLIN) || !readClient(clients[id], stamp)) {
				sock.close(); delete clients[id];
			}
		}
	}
}
