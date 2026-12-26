import { test, assert, assertEq, run } from "../harness.uc";
import { rmdir, unlink } from "fs";
import { captureStore } from "../../src/runtime/capture-store.uc";
import { NAMES, NOT_FOUND, captureToken, stubLink, handleCapture, settleCapture, cgiResponse } from "../../src/capture/request.uc";

const NOW = 1766668800;
const HWID = "270DD26E-1A2B-4C3D-9E8F-0123456789AB";
const TOKEN = "0123456789abcdef0123456789abcdef";
const HAPP = { URL: "/mb-capture/" + TOKEN, host: "192.168.1.1:8099", "user-agent": "Happ/3.13.0", "x-hwid": HWID,
	"x-device-os": "iOS", "accept-encoding": "gzip" };

function waiting() {
	return { sub: "cfg0a1b2c", created: NOW, expires: NOW + 600, state: "waiting", reject: null, headers: null,
		dropped: [], captured_at: null };
}

function get(headers, extra) {
	return { method: "GET", remote: "192.168.1.20", headers: headers, ...(extra || {}) };
}

function header(res, name) {
	for (let h in res.headers)
		if (h[0] == name)
			return h[1];
	return null;
}

test("token is exactly /<32 hex> after the prefix", function() {
	assertEq(captureToken("/" + TOKEN), TOKEN);
	for (let p in [null, "", "/", "/" + TOKEN + "/x", "/" + uc(TOKEN), TOKEN, "/../" + TOKEN])
		assertEq(captureToken(p), null, sprintf("%J", p));
});

test("waiting + GET with a valid x-hwid captures the filtered headers and answers the success stub", function() {
	let out = handleCapture(get(HAPP), waiting(), NOW + 30);
	assertEq(out.record, { ...waiting(), state: "captured",
		headers: [["user-agent", "Happ/3.13.0"], ["x-hwid", HWID], ["x-device-os", "iOS"]], captured_at: NOW + 30 });
	assertEq(out.response.status, "200 OK");
	assertEq(header(out.response, "Content-Type"), "text/plain");
	assertEq(header(out.response, "Profile-Title"), "base64:" + b64enc("monkey-business: захват"));
	assertEq(header(out.response, "Profile-Update-Interval"), "24");
	assertEq(b64dec(out.response.body), stubLink(NAMES.captured));
});

test("stub body decodes to one vless line whose fragment is the percent-encoded name", function() {
	let line = b64dec(handleCapture(get(HAPP), waiting(), NOW).response.body);
	assertEq(length(split(line, "\n")), 1);
	assert(index(line, "vless://00000000-0000-0000-0000-000000000000@127.0.0.1:1?security=none&type=tcp#") == 0, line);
	let fragment = substr(line, index(line, "#") + 1);
	assertEq(match(fragment, /^[A-Za-z0-9%._~-]+$/) != null, true, fragment);
	assertEq(index(fragment, "%E2%9C%85") == 0, true, fragment);
});

test("GET without a valid x-hwid keeps waiting with reject no_hwid and answers the hint stub", function() {
	let out = handleCapture(get({ "user-agent": "Happ/3.13.0", "x-device-model": "iPhone de Пётр" }), waiting(), NOW);
	assertEq(out.record, { ...waiting(), reject: "no_hwid", dropped: ["x-device-model"] });
	assertEq(b64dec(out.response.body), stubLink(NAMES.no_hwid));
});

test("a later valid GET after no_hwid captures and clears the reject", function() {
	let first = handleCapture(get({ "user-agent": "Happ" }), waiting(), NOW).record;
	let out = handleCapture(get(HAPP), first, NOW + 5);
	assertEq([out.record.state, out.record.reject, out.record.dropped], ["captured", null, []]);
});

test("repeat GET in captured answers the same stub and does not overwrite", function() {
	let captured = handleCapture(get(HAPP), waiting(), NOW).record;
	let out = handleCapture(get({ "x-hwid": "AAAAAAAAAAAAAAAA" }), captured, NOW + 60);
	assertEq(out.record, null);
	assertEq(b64dec(out.response.body), stubLink(NAMES.captured));
});

test("HEAD answers the stub headers without a body and never captures", function() {
	let out = handleCapture(get(HAPP, { method: "HEAD" }), waiting(), NOW);
	assertEq([out.record, out.response.status, out.response.body], [null, "200 OK", ""]);
	assertEq(header(out.response, "Profile-Update-Interval"), "24");
});

test("unknown or expired token is a bare 404", function() {
	for (let r in [null, { ...waiting(), expires: NOW }, { sub: "x" }])
		assertEq(handleCapture(get(HAPP), r, NOW), { response: { status: "404 Not Found", headers: [], body: "" }, record: null });
});

test("a client outside private ranges gets 404 even with a live token", function() {
	for (let a in ["8.8.8.8", "2001:db8::1", "", null])
		assertEq(handleCapture(get(HAPP, { remote: a }), waiting(), NOW).response.status, "404 Not Found", sprintf("%J", a));
	for (let a in ["10.0.2.2", "fd00::5", "fe80::1"])
		assertEq(handleCapture(get(HAPP, { remote: a }), waiting(), NOW).response.status, "200 OK", a);
});

test("methods other than GET/HEAD get 405 and change nothing", function() {
	for (let m in ["POST", "PUT", "DELETE", "OPTIONS"]) {
		let out = handleCapture(get(HAPP, { method: m }), waiting(), NOW);
		assertEq([out.response.status, out.record], ["405 Method Not Allowed", null], m);
	}
});

test("cgiResponse renders the status line, headers and body for uhttpd.send", function() {
	assertEq(cgiResponse({ status: "200 OK", headers: [["A", "1"], ["B", "2"]], body: "x" }), "Status: 200 OK\r\nA: 1\r\nB: 2\r\n\r\nx");
	assertEq(cgiResponse({ status: "404 Not Found", headers: [], body: "" }), "Status: 404 Not Found\r\n\r\n");
});

test("settle reads and writes only under the store lock", function() {
	let log = [], inside = false;
	let st = {
		locked: function(fn) { inside = true; let r = fn(); inside = false; return r; },
		read: function() { push(log, [ "read", inside ]); return waiting(); },
		write: function(t, r) { push(log, [ "write", inside, r.state ]); return true; },
	};
	let res = settleCapture(st, TOKEN, { method: "GET", remote: "192.168.1.5", headers: HAPP }, NOW);
	assertEq(log, [ [ "read", true ], [ "write", true, "captured" ] ]);
	assertEq(b64dec(res.body), stubLink(NAMES.captured));
	st.read = function() { return null; };
	assertEq(settleCapture(st, TOKEN, { method: "GET", remote: "192.168.1.5", headers: HAPP }, NOW), NOT_FOUND);
});

test("the real store lock serializes: a no_hwid write after a capture never downgrades it", function() {
	let dir = "/tmp/mb-settle-" + TOKEN, store = captureStore(dir), s = store.start("cfg", NOW);
	let get = { method: "GET", remote: "192.168.1.5" };
	settleCapture(store, s.token, { ...get, headers: HAPP }, NOW);
	settleCapture(store, s.token, { ...get, headers: { "user-agent": "Happ" } }, NOW);
	assertEq(store.read(s.token).state, "captured");
	store.remove(s.token);
	assertEq(settleCapture(store, s.token, { ...get, headers: HAPP }, NOW), NOT_FOUND);
	rmdir(dir); unlink(dir + ".lock");
});

exit(run());
