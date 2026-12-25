import { privateAddress, urlHost } from "../lib/private-ip.uc";

function ownerMode(sub) {
	return sub.send_hwid == "1" && sub.hwid_identity == "owner";
}

function ownerIdentity(ctx, id, sub, url, dev) {
	if (!ownerMode(sub))
		return null;
	let profile = ctx.loadOwner(id);
	if (profile == null)
		return { error: "owner_profile_missing" };
	if (dev && !privateAddress(urlHost(url)))
		return { error: "owner_dev" };
	return { headers: profile.headers };
}

export { ownerMode, ownerIdentity };
