import { test, assert, assertEq, run } from "../harness.uc";
import { validateHeaders, captureHeaders } from "../../src/lib/owner-headers.uc";
import { privateAddress, urlHost } from "../../src/lib/private-ip.uc";

const HWID = "270DD26E-1A2B-4C3D-9E8F-0123456789AB";

function bad(field, at) {
	return { error: "owner_invalid_header", field: field, index: at };
}

test("valid pairs are normalized to lowercase trimmed names and trimmed values in order", function() {
	assertEq(validateHeaders([[" User-Agent ", " Happ/3.13.0 "], ["X-HWID", HWID], ["x-device-os", "iOS"]]),
		{ headers: [["user-agent", "Happ/3.13.0"], ["x-hwid", HWID], ["x-device-os", "iOS"]] });
});

test("every denylisted transport name is refused, x-forwarded-* included", function() {
	for (let name in ["host", "connection", "keep-alive", "proxy-connection", "proxy-authorization", "te", "trailer",
		"transfer-encoding", "upgrade", "expect", "content-length", "content-type", "accept-encoding", "cookie",
		"authorization", "origin", "referer", "if-none-match", "if-modified-since", "range", "forwarded", "via",
		"x-real-ip", "x-forwarded-for", "x-forwarded-proto"])
		assertEq(validateHeaders([["x-hwid", HWID], [name, "v"]]), bad("name", 1), name);
});

test("names outside the regex and duplicates are refused", function() {
	for (let name in ["-x", "x_y", "a b", "", replace(sprintf("%065d", 0), /0/g, "a")])
		assertEq(validateHeaders([["x-hwid", HWID], [name, "v"]]).error,
			"owner_invalid_header", name);
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", "1"], ["X-A", "2"]]), bad("name", 2));
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a"]]), bad("name", 1));
});

test("values must be printable ASCII of 1..256 characters after trim", function() {
	assertEq(validateHeaders([["x-hwid", HWID], ["x-device-model", "iPhone de Пётр"]]), bad("value", 1));
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", "   "]]), bad("value", 1));
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", "a\tb"]]), bad("value", 1));
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", 5]]), bad("value", 1));
	let long = "";
	for (let i = 0; i < 256; i++) long += "a";
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", long]]).headers[1], ["x-a", long]);
	assertEq(validateHeaders([["x-hwid", HWID], ["x-a", long + "a"]]), bad("value", 1));
});

test("exactly one x-hwid with a Remnawave-shaped value is required", function() {
	assertEq(validateHeaders([["x-device-os", "iOS"]]), bad("x-hwid", null));
	assertEq(validateHeaders([["x-hwid", "short"]]), bad("value", 0));
	assertEq(validateHeaders([["x-hwid", "has space in it"]]), bad("value", 0));
	assertEq(validateHeaders([["x-hwid", HWID], ["x-hwid", HWID]]), bad("name", 1));
});

test("between one and thirty-two pairs", function() {
	assertEq(validateHeaders([]), bad("headers", null));
	assertEq(validateHeaders(null), bad("headers", null));
	let pairs = [["x-hwid", HWID]];
	for (let i = 1; i < 32; i++) push(pairs, ["x-h" + i, "v"]);
	assertEq(length(validateHeaders(pairs).headers), 32);
	push(pairs, ["x-h32", "v"]);
	assertEq(validateHeaders(pairs), bad("headers", null));
});

test("capture drops the uhttpd URL key and transport headers silently and reports bad values", function() {
	let c = captureHeaders({ URL: "/mb-capture/x", host: "192.168.1.1:8099", "user-agent": "Happ/3.13.0",
		"x-hwid": HWID, "x-device-model": "iPhone de Пётр", "accept-encoding": "gzip", "x-ver-os": "18.2" });
	assertEq(c, { headers: [["user-agent", "Happ/3.13.0"], ["x-hwid", HWID], ["x-ver-os", "18.2"]],
		dropped: ["x-device-model"], hwid: true });
	assertEq(validateHeaders(c.headers).headers, c.headers);
});

test("capture without a valid x-hwid is not a capture", function() {
	assertEq(captureHeaders({ "user-agent": "curl/8" }).hwid, false);
	let c = captureHeaders({ "user-agent": "Happ", "x-hwid": "bad" });
	assertEq([c.hwid, c.dropped, c.headers], [false, ["x-hwid"], [["user-agent", "Happ"]]]);
	assertEq(captureHeaders(null), { headers: [], dropped: [], hwid: false });
});

test("capture keeps at most thirty-two pairs", function() {
	let raw = { "x-hwid": HWID };
	for (let i = 0; i < 40; i++) raw["x-h" + i] = "v";
	let c = captureHeaders(raw);
	assertEq([length(c.headers), length(c.dropped)], [32, 9]);
});

test("private addresses: RFC1918, loopback, ULA, link-local, mapped; public and junk are not", function() {
	for (let a in ["10.0.2.2", "172.16.0.1", "172.31.255.255", "192.168.1.10", "127.0.0.1", "::1", "fd00::1",
		"fc12::5", "fe80::1%br-lan", "[fe80::2]", "::ffff:192.168.1.5"])
		assert(privateAddress(a), a);
	for (let a in ["8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1", "2001:db8::1", "fec0::1", "::ffff:8.8.8.8",
		"::2", "example.com", "", null])
		assert(!privateAddress(a), sprintf("%J", a));
});

test("urlHost extracts the host from https URLs with ports, userinfo and IPv6 literals", function() {
	assertEq(urlHost("https://10.0.2.2:8443/sub/a?x=1"), "10.0.2.2");
	assertEq(urlHost("https://user:pw@sub.example.net/api"), "sub.example.net");
	assertEq(urlHost("https://[fd00::1]:443/x"), "fd00::1");
	assertEq(urlHost("not a url"), null);
});

exit(run());
