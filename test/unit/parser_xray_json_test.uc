import { test, assert, assertEq, run } from "../harness.uc";
import { parse, detectFormat } from "../../src/parser/subscription.uc";
import { readfile } from "fs";

const RAW = readfile("test/fixtures/sub_xray_json.json");

test("an xray-json subscription takes single-server configs in provider order, then new balancer members", function() {
	let r = parse(RAW);
	assertEq(detectFormat(RAW), "json");
	assertEq(r.format, "json");
	assertEq(map(r.servers, (s) => s.tag), [ "🇳🇱 SMART NL-1", "🇩🇪 GO DE-1", "🇪🇪 FLEX EE-1", "Auto | Provider proxy-9" ]);
	assertEq(map(r.servers, (s) => s.protocol), [ "vless", "hysteria2", "vless", "vless" ]);
	assertEq(r.errors, [ "invalid address or port: Broken" ]);
});

test("a vless xhttp outbound keeps its tls and transport fields", function() {
	let s = parse(RAW).servers[0];
	assertEq([ s.address, s.port, s.uuid, s.flow, s.encryption ], [ "nl.example.com", 443, "11111111-1111-1111-1111-111111111111", "", "none" ]);
	assertEq([ s.security, s.sni, s.fingerprint, s.alpn, s.reality ], [ "tls", "nl.example.com", "firefox", [ "h2", "http/1.1" ], null ]);
	assertEq(s.transport, { type: "xhttp", path: "/nl/path", host: "nl.example.com", mode: "auto", serviceName: "" });
	assertEq(s.source, "subscription");
});

test("a vless reality outbound keeps reality keys and the vision flow", function() {
	let s = parse(RAW).servers[2];
	assertEq([ s.address, s.port, s.flow, s.security, s.sni, s.fingerprint ], [ "ee.example.com", 8443, "xtls-rprx-vision", "reality", "www.example.org", "chrome" ]);
	assertEq(s.reality, { publicKey: "PUBKEY", shortId: "ab12", spiderX: "/" });
	assertEq(s.transport.type, "tcp");
});

test("a hysteria v2 outbound becomes a hysteria2 server with its auth as the password", function() {
	let s = parse(RAW).servers[1];
	assertEq([ s.address, s.port, s.password, s.sni, s.insecure ], [ "de.example.com", 443, "33333333-3333-3333-3333-333333333333", "de.example.com", "0" ]);
	assertEq(s.transport.type, "quic");
});

test("hysteria v1, unknown protocols and malformed outbounds are skipped", function() {
	let v1 = [ { remarks: "old", outbounds: [ { protocol: "hysteria", settings: { address: "h.example.com", port: 443, version: 1 } } ] },
		{ remarks: "vmess", outbounds: [ { protocol: "vmess", settings: {} } ] },
		{ remarks: "junk", outbounds: [ null, 5, "x", { protocol: "vless", settings: { vnext: "no" } } ] },
		{ remarks: "none" }, null ];
	assertEq(parse(sprintf("%J", v1)).servers, []);
});

test("a single xray config object and broken json parse without crashing", function() {
	let one = parse(sprintf("%J", { remarks: "Solo", outbounds: [ { protocol: "vless", settings: { vnext: [ { address: "s.example.com", port: 443, users: [ { id: "u" } ] } ] } } ] }));
	assertEq(map(one.servers, (s) => [ s.tag, s.security, s.transport.type ]), [ [ "Solo", "none", "tcp" ] ]);
	let bad = parse("[{\"remarks\": ");
	assertEq(bad.servers, []);
	assert(length(bad.errors) == 1, "broken json is reported");
	assertEq(parse("{}").servers, []);
});

function cfg(name, o) {
	return { remarks: name, outbounds: [ o, { protocol: "freedom" } ] };
}

function vless(st, extra) {
	return { protocol: "vless", settings: { vnext: [ { address: "v.example.com", port: 443, users: [ { id: "u-1", ...(extra || {}) } ] } ] },
		streamSettings: st };
}

function hy(st, settings) {
	return { protocol: "hysteria", settings: { address: "h.example.com", port: 443, version: 2, ...(settings || {}) },
		streamSettings: { network: "hysteria", security: "tls", tlsSettings: { serverName: "h.example.com" }, ...st } };
}

function one(o) {
	return parse(sprintf("%J", [ cfg("X", o) ]));
}

test("a hysteria password with a percent sign survives as is", function() {
	let r = one(hy({ hysteriaSettings: { version: 2, auth: "ab%41cd%" } }));
	assertEq(r.servers[0].password, "ab%41cd%");
});

test("hysteria salamander and port hopping map to obfs and mport, quic params are client-only", function() {
	let s = one(hy({ hysteriaSettings: { version: 2, auth: "pw", udphop: { port: "20000-30000", interval: 30 } },
		finalmask: { udp: [ { type: "salamander", settings: { password: "obfs-pw" } } ], quicParams: { congestion: "bbr" } } })).servers[0];
	assertEq([ s.obfs, s.mport ], [ { type: "salamander", password: "obfs-pw" }, "20000-30000" ]);
	assertEq(one(hy({ hysteriaSettings: { auth: "pw", udphop: { port: 8443 } } })).servers[0].mport, "8443");
});

test("outbounds the router cannot reproduce are reported, not added", function() {
	let cases = [
		[ hy({ hysteriaSettings: { auth: "pw" }, finalmask: { udp: [ { type: "header-dns" } ] } }), "unsupported udp mask 'header-dns': X" ],
		[ hy({ hysteriaSettings: { auth: "pw" }, tlsSettings: { pinnedPeerCertificateChainSha256: [ "abc=" ] } }), "unsupported pinned certificate: X" ],
		[ hy({ hysteriaSettings: { auth: "pw" } }, { version: 1 }), "unsupported hysteria version: X" ],
		[ vless({ network: "tcp", tcpSettings: { header: { type: "http" } } }), "unsupported tcp header 'http': X" ],
		[ vless({ network: "raw", rawSettings: { header: { type: "http" } } }), "unsupported tcp header 'http': X" ],
		[ vless({ network: "raw", tcpSettings: {}, rawSettings: { header: { type: "http" } } }), "unsupported tcp header 'http': X" ],
		[ vless({ network: "tcp", finalmask: { tcp: [ { type: "header-custom" } ] } }), "unsupported tcp mask 'header-custom': X" ],
		[ { protocol: "vless", settings: { vnext: [ { address: "v.example.com", port: "443", users: [ { id: "u" } ] } ] } }, "invalid address or port: X" ],
	];
	for (let c in cases) {
		let r = one(c[0]);
		assertEq([ r.servers, r.errors ], [ [], [ c[1] ] ]);
	}
});

test("a tls hello fragment mask is client-only and kept out of the server", function() {
	let s = one(vless({ network: "tcp", security: "reality", realitySettings: { publicKey: "K", serverName: "r.example.org" },
		finalmask: { tcp: [ { type: "fragment", settings: { packets: "tlshello" } } ] } })).servers[0];
	assertEq([ s.security, s.reality.publicKey, s.transport.type ], [ "reality", "K", "tcp" ]);
});

test("splithttp, raw, ws and grpc transports keep their settings", function() {
	let t = (st) => one(vless(st)).servers[0].transport;
	assertEq(t({ network: "splithttp", splithttpSettings: { path: "/s", host: "h", mode: "packet-up" } }),
		{ type: "xhttp", path: "/s", host: "h", mode: "packet-up", serviceName: "" });
	assertEq(t({ network: "raw" }).type, "tcp");
	assertEq(t({ network: "xhttp", tcpSettings: { header: { type: "http" } } }).type, "xhttp");
	assertEq(t({ network: "ws", wsSettings: { path: "/w", headers: { Host: "old.example.com" } } }),
		{ type: "ws", path: "/w", host: "old.example.com", mode: "", serviceName: "" });
	assertEq(t({ network: "grpc", grpcSettings: { serviceName: "svc" } }).serviceName, "svc");
});

test("servers that differ only in sni or grpc service name are both kept", function() {
	let a = vless({ network: "grpc", security: "tls", grpcSettings: { serviceName: "a" }, tlsSettings: { serverName: "a.example.com" } });
	let b = vless({ network: "grpc", security: "tls", grpcSettings: { serviceName: "b" }, tlsSettings: { serverName: "a.example.com" } });
	let c = vless({ network: "grpc", security: "tls", grpcSettings: { serviceName: "a" }, tlsSettings: { serverName: "c.example.com" } });
	let r = parse(sprintf("%J", [ cfg("A", a), cfg("B", b), cfg("C", c), cfg("A again", a) ]));
	assertEq(map(r.servers, (s) => s.tag), [ "A", "B", "C" ]);
});

test("the flat xray vless settings form is accepted", function() {
	let s = one({ protocol: "vless", settings: { address: "f.example.com", port: 443, id: "u-flat", flow: "xtls-rprx-vision" },
		streamSettings: { network: "tcp", security: "tls" } }).servers[0];
	assertEq([ s.address, s.uuid, s.flow ], [ "f.example.com", "u-flat", "xtls-rprx-vision" ]);
});

exit(run());
