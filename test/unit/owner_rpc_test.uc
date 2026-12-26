import { test, assert, assertEq, run } from "../harness.uc";
import * as rpc from "../../src/rpcd/owner-rpc.uc";
import { NOW, HWID, PAIRS, ownerWorld } from "../ownerfixtures.uc";

function world(extra) {
	return ownerWorld({ a: { url: "https://sub.example.net/a", send_hwid: "1", ...(extra || {}) } });
}

test("identity view: router by default, no ack, no owner, raw send_hwid and capture availability", function() {
	let w = world();
	assertEq(rpc.subscriptionIdentity(w.ctx, { sub: "a" }), { identity: "router", ack: false, send_hwid: "1", dev: false,
		router: { headers: [ [ "user-agent", "monkey-business/x" ] ], hwid_available: false }, owner: null, capture_available: true });
	assertEq(rpc.subscriptionIdentity(w.ctx, { sub: "zz" }), { error: "unknown subscription" });
	w.cleanup();
});

test("owner_save needs ack, a known source and valid headers; it stores the normalized profile", function() {
	let w = world();
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS }), { error: "owner_ack_required" });
	assertEq(rpc.ownerAck(w.ctx, { sub: "a" }), { ack: true });
	assertEq(w.writes, [ [ "a", { owner_ack: "1" } ] ]);
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "paste", headers: PAIRS }), { error: "invalid source" });
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: [ [ "user-agent", "x" ] ] }),
		{ error: "owner_invalid_header", field: "x-hwid", index: null });
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: [ [ "X-HWID ", HWID ], [ "host", "evil" ] ] }),
		{ error: "owner_invalid_header", field: "name", index: 1 });
	let owner = { source: "manual", saved_at: NOW, captured_at: null, headers: PAIRS };
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS }), { owner: owner });
	assertEq(rpc.subscriptionIdentity(w.ctx, { sub: "a" }).owner, owner);
	w.cleanup();
});

test("a captured token of the same subscription gives captured_at and is consumed", function() {
	let w = world({ owner_ack: "1" });
	let s = w.ctx.captures.start("a", NOW - 30);
	w.ctx.captures.write(s.token, { ...s.record, state: "captured", headers: PAIRS, captured_at: NOW - 20 });
	let other = w.ctx.captures.start("b", NOW - 30);
	w.ctx.captures.write(other.token, { ...other.record, state: "captured", headers: PAIRS, captured_at: NOW - 10 });
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: other.token }).owner.captured_at, null);
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: s.token }).owner.captured_at, NOW - 20);
	assertEq(w.ctx.captures.read(s.token), null);
	w.cleanup();
});

test("editing a captured profile keeps captured_at; a failed write keeps the token", function() {
	let w = world({ owner_ack: "1" });
	let s = w.ctx.captures.start("a", NOW - 30);
	w.ctx.captures.write(s.token, { ...s.record, state: "captured", headers: PAIRS, captured_at: NOW - 20 });
	let save = w.ctx.saveOwner;
	w.ctx.saveOwner = function() { return null; };
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: s.token }), { error: "owner_store_failed" });
	assertEq(w.ctx.captures.read(s.token).state, "captured");
	w.ctx.saveOwner = save;
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: s.token }).owner.captured_at, NOW - 20);
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: s.token }).owner.captured_at, null);
	rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: "" });
	assertEq(rpc.subscriptionIdentity(w.ctx, { sub: "a" }).owner.captured_at, null);
	let again = w.ctx.captures.start("a", NOW - 30);
	w.ctx.captures.write(again.token, { ...again.record, state: "captured", headers: PAIRS, captured_at: NOW - 20 });
	rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: again.token });
	w.clock = NOW + 60;
	let edited = rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: "" }).owner;
	assertEq([ edited.source, edited.captured_at, edited.saved_at ], [ "capture", NOW - 20, NOW + 60 ]);
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS, token: "" }).owner.captured_at, null);
	assertEq(rpc.ownerSave(w.ctx, { sub: "a", source: "capture", headers: PAIRS, token: "" }).owner.captured_at, null);
	w.cleanup();
});

test("identity_set: owner needs ack and a profile, router clears the option", function() {
	let w = world();
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "guest" }), { error: "invalid identity" });
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "owner" }), { error: "owner_ack_required" });
	w.subs.a.owner_ack = "1";
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "owner" }), { error: "owner_profile_missing" });
	rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS });
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "owner" }), { identity: "owner" });
	assertEq(rpc.subscriptionIdentity(w.ctx, { sub: "a" }).identity, "owner");
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "router" }), { identity: "router" });
	assertEq(w.writes[length(w.writes) - 1], [ "a", { hwid_identity: null } ]);
	w.failWrite = true;
	assertEq(rpc.identitySet(w.ctx, { sub: "a", identity: "router" }), { error: "subscription_commit_failed" });
	w.cleanup();
});

test("owner_missing lists owner subscriptions without a valid profile", function() {
	let w = ownerWorld({ a: { send_hwid: "1", owner_ack: "1" }, b: { send_hwid: "1", hwid_identity: "owner" }, c: { send_hwid: "0" } });
	assertEq(rpc.ownerMissing(w.ctx), { missing: [ "b" ] });
	w.subs.a.hwid_identity = "owner";
	assertEq(rpc.ownerMissing(w.ctx), { missing: [ "a", "b" ] });
	rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS });
	assertEq(rpc.ownerMissing(w.ctx), { missing: [ "b" ] });
	w.cleanup();
});

test("owner_delete removes the profile and returns to router, ack stays", function() {
	let w = world({ owner_ack: "1" });
	rpc.ownerSave(w.ctx, { sub: "a", source: "manual", headers: PAIRS });
	rpc.identitySet(w.ctx, { sub: "a", identity: "owner" });
	assertEq(rpc.ownerDelete(w.ctx, { sub: "a" }), { identity: "router" });
	assertEq(w.ctx.loadOwner("a"), null);
	assertEq(w.subs.a.hwid_identity, null);
	assertEq(w.subs.a.owner_ack, "1");
	w.cleanup();
});

test("orphan profiles and capture tokens of deleted subscriptions are swept", function() {
	let w = world({ owner_ack: "1" });
	w.subs.b = { owner_ack: "1" };
	rpc.ownerSave(w.ctx, { sub: "b", source: "manual", headers: PAIRS });
	let t = w.ctx.captures.start("b", NOW).token;
	delete w.subs.b;
	rpc.subscriptionIdentity(w.ctx, { sub: "a" });
	assertEq(w.ctx.ownerSubs(), []);
	assertEq(w.ctx.captures.read(t), null);
	w.cleanup();
});

exit(run());
