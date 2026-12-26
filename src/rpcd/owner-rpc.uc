import { validateHeaders } from "../lib/owner-headers.uc";

function subject(ctx, args) {
	let id = (args != null && type(args.sub) == "string") ? args.sub : "";
	let sub = (id != "") ? ctx.getSubscription(id) : null;
	return sub != null ? { id: id, sub: sub } : null;
}

function sweepOrphans(ctx) {
	let gone = function(id) { return ctx.getSubscription(id) == null; };
	for (let id in ctx.ownerSubs())
		if (gone(id))
			ctx.removeOwner(id);
	ctx.captures.removeWhere(gone, ctx.now());
}

function ownerView(p) {
	return p == null ? null : { source: p.source, saved_at: p.saved_at, captured_at: p.captured_at, headers: p.headers };
}

function subscriptionIdentity(ctx, args) {
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	sweepOrphans(ctx);
	return {
		identity: s.sub.hwid_identity == "owner" ? "owner" : "router",
		ack: s.sub.owner_ack == "1",
		send_hwid: s.sub.send_hwid,
		dev: (ctx.getGlobal() || {}).dev == "1",
		router: ctx.routerHeaders(),
		owner: ownerView(ctx.loadOwner(s.id)),
		capture_available: ctx.captureAvailable(),
	};
}

function ownerMissing(ctx) {
	let out = [];
	for (let sub in ctx.getSubscriptions())
		if (sub.hwid_identity == "owner" && ctx.loadOwner(sub[".name"]) == null)
			push(out, sub[".name"]);
	return { missing: out };
}

function identitySet(ctx, args) {
	let identity = (args != null) ? args.identity : null;
	if (identity != "router" && identity != "owner")
		return { error: "invalid identity" };
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	if (identity == "owner" && s.sub.owner_ack != "1")
		return { error: "owner_ack_required" };
	if (identity == "owner" && ctx.loadOwner(s.id) == null)
		return { error: "owner_profile_missing" };
	if (!ctx.setSubOptions(s.id, { hwid_identity: identity == "owner" ? "owner" : null }))
		return { error: "subscription_commit_failed" };
	return { identity: identity };
}

function ownerAck(ctx, args) {
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	if (!ctx.setSubOptions(s.id, { owner_ack: "1" }))
		return { error: "subscription_commit_failed" };
	return { ack: true };
}

function capturedRecord(ctx, id, token) {
	let record = ctx.captures.read(token);
	return (record != null && record.sub == id && record.state == "captured") ? record : null;
}

function keptCapturedAt(ctx, id) {
	let previous = ctx.loadOwner(id);
	return (previous != null && previous.source == "capture") ? previous.captured_at : null;
}

function ownerSave(ctx, args) {
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	if (s.sub.owner_ack != "1")
		return { error: "owner_ack_required" };
	let source = args.source;
	if (source != "capture" && source != "manual")
		return { error: "invalid source" };
	let checked = validateHeaders(args.headers);
	if (checked.error != null)
		return checked;
	let edit = args.token == null || args.token == "";
	let out = ctx.captures.locked(function() {
		let record = (source == "capture" && !edit) ? capturedRecord(ctx, s.id, args.token) : null;
		let captured = record != null ? record.captured_at : (source == "capture" && edit ? keptCapturedAt(ctx, s.id) : null);
		let saved = ctx.saveOwner(s.id, { v: 1, source: source, saved_at: ctx.now(), captured_at: captured, headers: checked.headers });
		return { saved: saved, record: record };
	});
	if (out.saved == null)
		return { error: "owner_store_failed" };
	if (out.record != null)
		ctx.captures.remove(args.token);
	return { owner: ownerView(out.saved) };
}

function ownerDelete(ctx, args) {
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	ctx.removeOwner(s.id);
	if (!ctx.setSubOptions(s.id, { hwid_identity: null }))
		return { error: "subscription_commit_failed" };
	return { identity: "router" };
}

export { subject, sweepOrphans, subscriptionIdentity, ownerMissing, identitySet, ownerAck, ownerSave, ownerDelete };
