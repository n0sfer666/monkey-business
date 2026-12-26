function subscriptionHwid(ctx, args) {
	let id = (args != null && type(args.sub) == "string") ? args.sub : "";
	let send = (args != null) ? args.send : null;
	if (type(send) != "bool")
		return { error: "invalid send" };
	if (id == "" || ctx.getSubscription(id) == null)
		return { error: "unknown subscription" };
	let value = send ? "1" : "0";
	if (!ctx.setSendHwid(id, value))
		return { error: "subscription_commit_failed" };
	return { send_hwid: value };
}

export { subscriptionHwid };
