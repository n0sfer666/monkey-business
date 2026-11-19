import { domainName, publicIpv4 } from './corporate.uc';

const MAX_PACKET = 4096;
const A = 1, AAAA = 28;
const A_HEADER = chr(0xc0) + '\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04';

function uint16(packet, offset) {
	return (ord(packet, offset) << 8) | ord(packet, offset + 1);
}

function put16(value) { return chr(value >> 8) + chr(value & 255); }

function parseQuestion(packet) {
	if (type(packet) != 'string' || length(packet) < 17 || length(packet) > MAX_PACKET) return null;
	let flags = uint16(packet, 2), additional = uint16(packet, 10);
	if ((flags & ~0x0130) || uint16(packet, 4) != 1 || uint16(packet, 6) || uint16(packet, 8) || additional > 1)
		return null;
	let offset = 12, labels = [];
	while (offset < length(packet)) {
		let size = ord(packet, offset++);
		if (size == 0) break;
		// A sole question cannot point to an earlier name. Never follow compression
		// pointers, nor ambiguously decode dot or NUL bytes within a label.
		if (size > 63 || offset + size >= length(packet) || offset + size >= 12 + 255) return null;
		let label = substr(packet, offset, size);
		if (!match(label, /^[a-zA-Z0-9-]+$/)) return null;
		push(labels, label);
		offset += size;
	}
	if (offset + 4 > length(packet)) return null;
	let name = domainName(join('.', labels)), kind = uint16(packet, offset);
	if (name == null || (kind != A && kind != AAAA) || uint16(packet, offset + 2) != 1) return null;
	let end = offset + 4, capacity = 512;
	if (additional) {
		if (end + 11 > length(packet) || ord(packet, end) || uint16(packet, end + 1) != 41 ||
			uint16(packet, end + 5)) return null;
		let optEnd = end + 11 + uint16(packet, end + 9);
		if (optEnd != length(packet)) return null;
		for (let pos = end + 11; pos < optEnd;) {
			if (pos + 4 > optEnd) return null;
			pos += 4 + uint16(packet, pos + 2);
			if (pos > optEnd) return null;
		}
		capacity = min(MAX_PACKET, max(512, uint16(packet, end + 3)));
	} else if (end != length(packet)) return null;
	return { name, kind, flags, additional, capacity, id: substr(packet, 0, 2), question: substr(packet, 12, end - 12) };
}

function dnsReply(query, entries, now, tcp) {
	let answers = '', seen = {}, count = 0, truncated = false, valid_until = null;
	let opt = query.additional ? '\x00\x00\x29' + put16(MAX_PACKET) + '\x00\x00\x00\x00\x00\x00' : '';
	let capacity = (tcp ? 65535 : query.capacity) - 12 - length(query.question) - length(opt);
	if (query.kind == A && type(entries) == 'array' && (type(now) == 'int' || type(now) == 'double')) {
		for (let entry in entries) {
			if (type(entry) != 'object' || (type(entry.until) != 'int' && type(entry.until) != 'double') ||
				!(entry.until > now) || !publicIpv4(entry.address) || seen[entry.address]) continue;
			if (length(answers) + 16 > capacity) {
				answers = ''; count = 0; truncated = true; valid_until = null;
				break;
			}
			valid_until = valid_until == null ? entry.until : min(valid_until, entry.until);
			seen[entry.address] = true;
			count++;
			answers += A_HEADER;
			for (let octet in split(entry.address, '.')) answers += chr(int(octet));
		}
	}
	let flags = 0x8400 | (query.flags & 0x0110); // QR and AA; mirror RD and CD.
	if (truncated) flags |= 0x0200;
	let packet = query.id + put16(flags) + '\x00\x01' + put16(count) + '\x00\x00' +
		put16(query.additional) + query.question + answers + opt;
	return { packet, valid_until };
}

export { MAX_PACKET, uint16, put16, parseQuestion, dnsReply };
