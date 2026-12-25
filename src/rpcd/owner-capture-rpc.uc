import { TTL, validToken } from "../runtime/capture-store.uc";
import { subject, sweepOrphans } from "./owner-rpc.uc";

function captureStart(ctx, args) {
	let s = subject(ctx, args);
	if (s == null)
		return { error: "unknown subscription" };
	if (s.sub.owner_ack != "1")
		return { error: "owner_ack_required" };
	if (!ctx.captureAvailable())
		return { error: "capture_unavailable" };
	sweepOrphans(ctx);
	let started = ctx.captures.start(s.id, ctx.now());
	if (started.error != null)
		return { error: started.error };
	let url = ctx.captureUrl(started.token);
	if (url == null) {
		ctx.captures.remove(started.token);
		return { error: "capture_unavailable" };
	}
	return { token: started.token, url: url, expires_in: TTL };
}

function capturePoll(ctx, args) {
	let token = (args != null) ? args.token : null, now = ctx.now();
	let record = validToken(token) ? ctx.captures.read(token) : null;
	if (record == null)
		return { error: "unknown token" };
	if (ctx.getSubscription(record.sub) == null) {
		ctx.captures.remove(token);
		return { error: "unknown token" };
	}
	if (record.expires <= now) {
		ctx.captures.remove(token);
		return { state: "expired", reject: null, expires_in: 0 };
	}
	let out = { state: record.state, reject: record.reject, dropped: record.dropped || [], expires_in: record.expires - now };
	if (record.state == "captured")
		out.headers = record.headers;
	return out;
}

function captureCancel(ctx, args) {
	let token = (args != null) ? args.token : null;
	if (validToken(token))
		ctx.captures.remove(token);
	return { ok: true };
}

export { captureStart, capturePoll, captureCancel };
