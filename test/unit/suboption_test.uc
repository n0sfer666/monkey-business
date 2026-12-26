import { test, assertEq, run } from "../harness.uc";
import { subscriptionHwid } from "../../src/rpcd/sub-option.uc";
import { mkState, mockCtx, srv, sub } from "../subfixtures.uc";

function state(extra) {
	return mkState([ srv("a1", "1.0.0.1", "a") ], [ sub("a", { url: "https://sub.example.net/a", ...extra }) ], "a");
}

test("subscriptionHwid writes 1 and 0 unconditionally, over auto and over a manual choice", function() {
	let st = state({});
	assertEq(subscriptionHwid(mockCtx(st), { sub: "a", send: true }), { send_hwid: "1" });
	assertEq(st.sendHwid, { a: "1" });
	assertEq(subscriptionHwid(mockCtx(st), { sub: "a", send: false }), { send_hwid: "0" });
	assertEq(st.sendHwid, { a: "0" });
	assertEq(subscriptionHwid(mockCtx(st), { sub: "a", send: true }), { send_hwid: "1" });
	assertEq(st.subs[0].send_hwid, "1");
});

test("subscriptionHwid rejects a missing or non-boolean send without writing", function() {
	let st = state({});
	for (let v in [ null, "1", 1, "" ])
		assertEq(subscriptionHwid(mockCtx(st), { sub: "a", send: v }), { error: "invalid send" });
	assertEq(subscriptionHwid(mockCtx(st), null), { error: "invalid send" });
	assertEq(st.sendHwid, {});
});

test("subscriptionHwid rejects an unknown or empty subscription id", function() {
	let st = state({});
	assertEq(subscriptionHwid(mockCtx(st), { sub: "zzz", send: true }), { error: "unknown subscription" });
	assertEq(subscriptionHwid(mockCtx(st), { sub: "", send: true }), { error: "unknown subscription" });
	assertEq(subscriptionHwid(mockCtx(st), { send: true }), { error: "unknown subscription" });
	assertEq(st.sendHwid, {});
});

test("subscriptionHwid reports a failed commit", function() {
	let st = state({});
	let ctx = mockCtx(st);
	ctx.setSendHwid = function() { return false; };
	assertEq(subscriptionHwid(ctx, { sub: "a", send: false }), { error: "subscription_commit_failed" });
});

exit(run());
