import { test, assertEq, run } from "../harness.uc";
import { readfile } from "fs";
import * as hsub from "../../src/rpcd/subscription.uc";
import { mkState, mockCtx, srv, sub, tags } from "../subfixtures.uc";

const URL = "https://sub.example.net/api/sub/token123";
const LOCAL = "https://10.0.2.2:8443/sub/token123";
const HWID = "0123456789abcdef0123456789abcdef";
const XCONNECT = readfile("test/fixtures/sub_hwid_placeholder.txt");
const REAL = "vless://11111111-2222-3333-4444-555555555555@nl.example.net:443?security=reality&pbk=k&sni=x&type=tcp#NL";
const PROFILE = [ [ "user-agent", "Happ/3.13.0" ], [ "x-hwid", "270DD26E-AAAA-BBBB" ], [ "x-device-os", "iOS" ] ];

function ok(body) { return { status: 200, body: body, userinfo: "", hwid_headers: {} }; }

function state(extra, responses, url) {
	url = url || URL;
	let st = mkState([ srv("old", "1.0.0.1", "a") ], [ sub("a", { url: url, ...extra }) ], "a");
	st.hwid = HWID;
	st.owners = { a: { v: 1, source: "capture", headers: PROFILE } };
	st.fetched[url] = responses;
	return st;
}

function update(st) {
	return hsub.subscriptionUpdate(mockCtx(st), { sub: "a" });
}

const OWNER = { send_hwid: "1", hwid_identity: "owner" };

test("owner: only the profile headers leave, the list is replaced", function() {
	let st = state(OWNER, [ ok(REAL) ]);
	assertEq(update(st).added, 1);
	assertEq(st.fetchLog, [ { url: URL, owner: PROFILE } ]);
	assertEq(tags(st.servers), [ "NL" ]);
});

test("owner: placeholders or 404+HWID -> owner_rejected, list kept, no router retry", function() {
	for (let resp in [ ok(XCONNECT), { status: 404, body: "", userinfo: "", hwid_headers: { "x-hwid-active": "true" } } ]) {
		let st = state(OWNER, [ resp, ok(REAL) ]);
		assertEq(update(st), { error: "owner_rejected", kept: 1 });
		assertEq(length(st.fetchLog), 1);
		assertEq(st.fetchLog[0].owner, PROFILE);
		assertEq(tags(st.servers), [ "old" ]);
		assertEq(st.sendHwid, {});
	}
});

test("owner: device limit and transport failure keep their own errors", function() {
	let limit = state(OWNER, [ { status: 200, body: REAL, userinfo: "", hwid_headers: { "x-hwid-max-devices-reached": "true" } } ]);
	assertEq(update(limit), { error: "hwid_device_limit", kept: 1 });
	let failed = state(OWNER, [ null ]);
	assertEq(update(failed), { error: "fetch failed", kept: 1 });
});

test("owner without a valid profile -> owner_profile_missing, nothing sent", function() {
	let st = state(OWNER, [ ok(REAL) ]);
	st.owners = {};
	assertEq(update(st), { error: "owner_profile_missing", kept: 1 });
	assertEq(st.fetchLog, []);
});

test("global.dev=1: the profile goes only to a private-IP host", function() {
	let st = state(OWNER, [ ok(REAL) ]);
	st.global.dev = "1";
	assertEq(update(st), { error: "owner_dev", kept: 1 });
	assertEq(st.fetchLog, []);
	let local = state(OWNER, [ ok(REAL) ], LOCAL);
	local.global.dev = "1";
	assertEq(update(local).added, 1);
	assertEq(local.fetchLog, [ { url: LOCAL, owner: PROFILE } ]);
});

test("owner identity without send_hwid=1 keeps the router path", function() {
	for (let mode in [ "0", null ]) {
		let st = state({ send_hwid: mode, hwid_identity: "owner" }, [ ok(REAL) ]);
		assertEq(update(st).added, 1);
		assertEq(st.fetchLog, [ { url: URL, hwid: null } ]);
	}
	let auto = state({ hwid_identity: "owner" }, [ ok(XCONNECT), ok(REAL) ]);
	assertEq(update(auto).added, 1);
	assertEq(auto.fetchLog, [ { url: URL, hwid: null }, { url: URL, hwid: HWID } ]);
	assertEq(auto.sendHwid, { a: "1" });
});

test("regression: router identity sends exactly what it sent before the feature", function() {
	for (let identity in [ null, "router" ]) {
		let st = state({ send_hwid: "1", hwid_identity: identity }, [ ok(XCONNECT) ]);
		assertEq(update(st), { error: "hwid_rejected", kept: 1 });
		assertEq(st.fetchLog, [ { url: URL, hwid: HWID } ]);
	}
});

exit(run());
