import { parse } from "../parser/subscription.uc";
import { placeholderVerdict } from "../parser/placeholder.uc";
import { ownerIdentity } from "./sub-identity.uc";

function classify(resp, url) {
	if (resp == null || type(resp.status) != "int")
		return { kind: "failed" };
	let hh = (type(resp.hwid_headers) == "object") ? resp.hwid_headers : {};
	if (lc(hh["x-hwid-max-devices-reached"] || "") == "true")
		return { kind: "limit" };
	if (resp.status == 404 && (length(keys(hh)) > 0 || match(resp.body || "", /hwid/i) != null))
		return { kind: "hwid" };
	if (resp.status < 200 || resp.status > 299 || resp.body == null || resp.body == "")
		return { kind: "failed" };
	let parsed = parse(resp.body);
	let p = placeholderVerdict(parsed.servers, url);
	if (p.placeholder)
		return { kind: p.hwid ? "hwid" : "placeholder" };
	return { kind: "ok", resp: resp, parsed: parsed };
}

function failure(v, mode, dev, sent) {
	if (v.kind == "failed") return "fetch failed";
	if (v.kind == "limit") return "hwid_device_limit";
	if (sent) return "hwid_rejected";
	if (v.kind == "placeholder") return "placeholder_servers";
	if (dev) return "hwid_dev";
	if (mode != null && mode != "1") return "hwid_required";
	return "hwid_unavailable";
}

function ownerFailure(v) {
	if (v.kind == "failed") return "fetch failed";
	if (v.kind == "limit") return "hwid_device_limit";
	return "owner_rejected";
}

function fetchOwner(ctx, owner, url) {
	let v = (owner.error == null) ? classify(ctx.fetchOwnerSubscription(url, owner.headers), url) : null;
	if (v != null && v.kind == "ok")
		return { resp: v.resp, parsed: v.parsed, enable: null };
	return { error: owner.error || ownerFailure(v), kept: length(ctx.getServers()) };
}

function fetchChecked(ctx, id, sub, url) {
	let g = ctx.getGlobal() || {};
	let dev = g.dev == "1", mode = sub.send_hwid;
	let owner = ownerIdentity(ctx, id, sub, url, dev);
	if (owner != null)
		return fetchOwner(ctx, owner, url);
	let hwid = (mode == "1" && !dev) ? ctx.deviceHwid() : null;
	let sent = hwid != null, enable = null;
	let v = classify(ctx.fetchSubscription(url, hwid), url);
	if (v.kind == "hwid" && !sent && !dev && mode == null) {
		hwid = ctx.deviceHwid();
		if (hwid != null) {
			enable = "1";
			sent = true;
			v = classify(ctx.fetchSubscription(url, hwid), url);
		}
	}
	if (v.kind == "ok")
		return { resp: v.resp, parsed: v.parsed, enable: enable };
	if (enable != null)
		ctx.enableSendHwid(id, sub.url);
	return { error: failure(v, mode, dev, sent), kept: length(ctx.getServers()) };
}

function settle(ctx, id, sub, got, result) {
	if (result != null && result.error != null && got.enable != null)
		ctx.enableSendHwid(id, sub.url);
	return result;
}

export { classify, fetchChecked, settle };
