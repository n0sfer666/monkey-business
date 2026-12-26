import { test, assertEq, run } from "../harness.uc";
import { readfile } from "fs";
import * as hsub from "../../src/rpcd/subscription.uc";
import { mkState, mockCtx, srv, sub, tags } from "../subfixtures.uc";

const URL = "https://sub.example.net/api/sub/token123";
const HWID = "0123456789abcdef0123456789abcdef";
const XCONNECT = readfile("test/fixtures/sub_hwid_placeholder.txt");
const REAL = "vless://11111111-2222-3333-4444-555555555555@nl.example.net:443?security=reality&pbk=k&sni=x&type=tcp#NL";
const BARE = "vless://00000000-0000-0000-0000-000000000001@1.2.3.4:443?security=none&type=tcp#Support";

function ok(body) { return { status: 200, body: body, userinfo: "", hwid_headers: {} }; }
function stub() { return ok(XCONNECT); }

function state(mode, responses) {
	let extra = { url: URL };
	if (mode != null)
		extra.send_hwid = mode;
	let st = mkState([ srv("old", "1.0.0.1", "a") ], [ sub("a", extra) ], "a");
	st.hwid = HWID;
	st.fetched[URL] = responses;
	return st;
}

function update(st) {
	return hsub.subscriptionUpdate(mockCtx(st), { sub: "a" });
}

function sentHwids(st) {
	return map(st.fetchLog, function(f) { return f.hwid; });
}

test("xConnect placeholders never replace the server list", function() {
	let st = state("0", [ stub() ]);
	assertEq(update(st), { error: "hwid_required", kept: 1 });
	assertEq(tags(st.servers), [ "old" ]);
	assertEq(sentHwids(st), [ null ]);
	assertEq(st.sendHwid, {});
});

test("placeholders without an HWID hint -> placeholder_servers, list kept", function() {
	let st = state(null, [ ok(BARE) ]);
	assertEq(update(st), { error: "placeholder_servers", kept: 1 });
	assertEq(tags(st.servers), [ "old" ]);
	assertEq(sentHwids(st), [ null ]);
});

test("auto: placeholders with HWID -> send_hwid=1 -> one retry with HWID -> real list", function() {
	let st = state(null, [ stub(), ok(REAL) ]);
	let r = update(st);
	assertEq(r.added, 1);
	assertEq(tags(st.servers), [ "NL" ]);
	assertEq(sentHwids(st), [ null, HWID ]);
	assertEq(st.subs[0].send_hwid, "1");
});

test("auto: 404 with an x-hwid-* header or HWID in the body triggers the retry", function() {
	let byHeader = state(null, [ { status: 404, body: "", userinfo: "", hwid_headers: { "x-hwid-not-supported": "false" } }, ok(REAL) ]);
	assertEq(update(byHeader).added, 1);
	assertEq(sentHwids(byHeader), [ null, HWID ]);
	let byBody = state(null, [ { status: 404, body: "HWID is required", userinfo: "", hwid_headers: {} }, ok(REAL) ]);
	assertEq(update(byBody).added, 1);
	assertEq(byBody.subs[0].send_hwid, "1");
});

test("auto-enable is stored in the same transaction as the server list", function() {
	let st = state(null, [ stub(), ok(REAL) ]), stored = [];
	let ctx = mockCtx(st);
	ctx.storeSubscription = function(id, url, servers, info, sendHwid) { push(stored, [ id, tags(servers), sendHwid ]); return true; };
	ctx.setSendHwid = function() { die("separate write"); };
	assertEq(hsub.subscriptionUpdate(ctx, { sub: "a" }).added, 1);
	assertEq(stored, [ [ "a", [ "NL" ], "1" ] ]);
});

test("auto: retry still placeholders -> hwid_rejected, list kept, send_hwid=1 written anyway", function() {
	let st = state(null, [ stub(), stub() ]);
	assertEq(update(st), { error: "hwid_rejected", kept: 1 });
	assertEq(tags(st.servers), [ "old" ]);
	assertEq(st.sendHwid, { a: "1" });
	assertEq(length(st.fetchLog), 2);
});

test("auto: retry hits the device limit -> hwid_device_limit, send_hwid=1 kept", function() {
	let st = state(null, [ stub(), { status: 404, body: "", userinfo: "", hwid_headers: { "x-hwid-max-devices-reached": "true" } } ]);
	assertEq(update(st), { error: "hwid_device_limit", kept: 1 });
	assertEq(st.sendHwid, { a: "1" });
});

test("device limit on the first response -> no retry", function() {
	let st = state(null, [ { status: 200, body: REAL, userinfo: "", hwid_headers: { "x-hwid-max-devices-reached": "TRUE" } } ]);
	assertEq(update(st), { error: "hwid_device_limit", kept: 1 });
	assertEq(length(st.fetchLog), 1);
	assertEq(tags(st.servers), [ "old" ]);
});

test("send_hwid=1: HWID goes with the first request; placeholders -> hwid_rejected", function() {
	let st = state("1", [ stub() ]);
	assertEq(update(st), { error: "hwid_rejected", kept: 1 });
	assertEq(sentHwids(st), [ HWID ]);
	let good = state("1", [ ok(REAL) ]);
	assertEq(update(good).added, 1);
	assertEq(sentHwids(good), [ HWID ]);
	assertEq(good.sendHwid, {});
});

test("send_hwid=0: x-hwid never leaves, no auto-enable, hwid_required", function() {
	for (let resp in [ stub(), { status: 404, body: "", userinfo: "", hwid_headers: { "x-hwid-active": "true" } } ]) {
		let st = state("0", [ resp, ok(REAL) ]);
		assertEq(update(st), { error: "hwid_required", kept: 1 });
		assertEq(sentHwids(st), [ null ]);
		assertEq(st.subs[0].send_hwid, "0");
	}
});

test("global.dev=1: x-hwid never leaves, hwid_dev, nothing written", function() {
	for (let mode in [ null, "1" ]) {
		let st = state(mode, [ stub(), ok(REAL) ]);
		st.global.dev = "1";
		assertEq(update(st), { error: "hwid_dev", kept: 1 });
		assertEq(sentHwids(st), [ null ]);
		assertEq(st.sendHwid, {});
	}
	let real = state("1", [ ok(REAL) ]);
	real.global.dev = "1";
	assertEq(update(real).added, 1);
	assertEq(sentHwids(real), [ null ]);
});

test("no HWID source on the device -> hwid_unavailable, no auto-enable", function() {
	for (let mode in [ null, "1" ]) {
		let st = state(mode, [ stub(), ok(REAL) ]);
		st.hwid = null;
		assertEq(update(st), { error: "hwid_unavailable", kept: 1 });
		assertEq(sentHwids(st), [ null ]);
		assertEq(st.sendHwid, {});
	}
});

test("plain 404 and 5xx stay fetch failed", function() {
	for (let resp in [ { status: 404, body: "not found", userinfo: "", hwid_headers: {} }, { status: 502, body: "HWID", userinfo: "", hwid_headers: {} } ]) {
		let st = state(null, [ resp ]);
		assertEq(update(st), { error: "fetch failed", kept: 1 });
		assertEq(length(st.fetchLog), 1);
	}
});

test("send_hwid switched off manually during the retry is not overwritten", function() {
	let st = state(null, [ stub(), ok(REAL) ]);
	let ctx = mockCtx(st), fetch = ctx.fetchSubscription;
	ctx.fetchSubscription = function(u, h) {
		if (h != null) st.subs[0].send_hwid = "0";
		return fetch(u, h);
	};
	assertEq(hsub.subscriptionUpdate(ctx, { sub: "a" }).added, 1);
	assertEq(st.subs[0].send_hwid, "0");
	assertEq(st.sendHwid, {});
});

test("manual switch-off during a failed retry is not overwritten", function() {
	let st = state(null, [ stub(), stub() ]);
	let ctx = mockCtx(st), fetch = ctx.fetchSubscription;
	ctx.fetchSubscription = function(u, h) {
		if (h != null) st.subs[0].send_hwid = "0";
		return fetch(u, h);
	};
	assertEq(hsub.subscriptionUpdate(ctx, { sub: "a" }), { error: "hwid_rejected", kept: 1 });
	assertEq(st.subs[0].send_hwid, "0");
	assertEq(st.sendHwid, {});
});

test("retry passes classification but the update fails later -> send_hwid=1 still written", function() {
	let st = state(null, [ stub(), ok("not a subscription") ]);
	assertEq(update(st).error, "no servers parsed");
	assertEq(st.sendHwid, { a: "1" });
	let busy = state(null, [ stub(), ok(REAL) ]), ctx = mockCtx(busy);
	ctx.withMutation = function() { return { error: "busy" }; };
	assertEq(hsub.subscriptionUpdate(ctx, { sub: "a" }), { error: "busy" });
	assertEq(busy.sendHwid, { a: "1" });
	assertEq(tags(busy.servers), [ "old" ]);
});

test("subscriptionAdd with placeholders and no HWID drops the new subscription", function() {
	let st = state(null, null);
	st.hwid = null;
	st.hex = [ "0badc0de" ];
	st.fetched["https://sub.example.net/new"] = [ stub() ];
	let r = hsub.subscriptionAdd(mockCtx(st), { name: "X", url: "https://sub.example.net/new" });
	assertEq(r, { error: "hwid_unavailable" });
	assertEq(map(st.subs, function(s) { return s[".name"]; }), [ "a" ]);
	assertEq(tags(st.servers), [ "old" ]);
});

exit(run());
