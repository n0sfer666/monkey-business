import { test, assert, assertEq, run } from "../harness.uc";
import * as cap from "../../src/rpcd/owner-capture-rpc.uc";
import { NOW, PAIRS, ownerWorld } from "../ownerfixtures.uc";

function world(ack) {
	return ownerWorld({ a: { owner_ack: ack ? "1" : null }, b: { owner_ack: "1" }, c: { owner_ack: "1" }, d: { owner_ack: "1" }, e: { owner_ack: "1" } });
}

test("start: ack, availability, URL from the server, 600s", function() {
	let w = world(false);
	assertEq(cap.captureStart(w.ctx, { sub: "a" }), { error: "owner_ack_required" });
	assertEq(cap.captureStart(w.ctx, { sub: "nope" }), { error: "unknown subscription" });
	w.subs.a.owner_ack = "1";
	w.available = false;
	assertEq(cap.captureStart(w.ctx, { sub: "a" }), { error: "capture_unavailable" });
	w.available = true;
	let s = cap.captureStart(w.ctx, { sub: "a" });
	assertEq(s, { token: s.token, url: "http://192.168.1.1:8099/mb-capture/" + s.token, expires_in: 600 });
	w.url = null;
	assertEq(cap.captureStart(w.ctx, { sub: "b" }), { error: "capture_unavailable" });
	assertEq(length(w.ctx.captures.sweep(NOW)), 1);
	w.cleanup();
});

test("start: a fifth live capture is capture_busy", function() {
	let w = world(true);
	for (let id in [ "a", "b", "c", "d" ])
		assert(cap.captureStart(w.ctx, { sub: id }).token != null, id);
	assertEq(cap.captureStart(w.ctx, { sub: "e" }), { error: "capture_busy" });
	w.cleanup();
});

test("poll: waiting, hint, captured with headers, expired, unknown and orphan tokens", function() {
	let w = world(true);
	let t = cap.captureStart(w.ctx, { sub: "a" }).token;
	w.clock = NOW + 100;
	assertEq(cap.capturePoll(w.ctx, { token: t }), { state: "waiting", reject: null, dropped: [], expires_in: 500 });
	let r = w.ctx.captures.read(t);
	w.ctx.captures.write(t, { ...r, reject: "no_hwid", dropped: [ "x-hwid" ] });
	assertEq(cap.capturePoll(w.ctx, { token: t }), { state: "waiting", reject: "no_hwid", dropped: [ "x-hwid" ], expires_in: 500 });
	w.ctx.captures.write(t, { ...r, state: "captured", headers: PAIRS, captured_at: NOW + 90 });
	assertEq(cap.capturePoll(w.ctx, { token: t }), { state: "captured", reject: null, dropped: [], expires_in: 500, headers: PAIRS });
	w.clock = NOW + 600;
	assertEq(cap.capturePoll(w.ctx, { token: t }), { state: "expired", reject: null, expires_in: 0 });
	assertEq(cap.capturePoll(w.ctx, { token: t }), { error: "unknown token" });
	assertEq(cap.capturePoll(w.ctx, { token: "../../etc/passwd" }), { error: "unknown token" });
	let o = cap.captureStart(w.ctx, { sub: "b" }).token;
	delete w.subs.b;
	assertEq(cap.capturePoll(w.ctx, { token: o }), { error: "unknown token" });
	assertEq(w.ctx.captures.read(o), null);
	w.cleanup();
});

test("cancel removes the token and always answers ok", function() {
	let w = world(true);
	let t = cap.captureStart(w.ctx, { sub: "a" }).token;
	assertEq(cap.captureCancel(w.ctx, { token: t }), { ok: true });
	assertEq(w.ctx.captures.read(t), null);
	assertEq(cap.captureCancel(w.ctx, { token: 5 }), { ok: true });
	w.cleanup();
});

exit(run());
