function urlHost(url) {
	let rest = replace(type(url) == 'string' ? url : '', /^[A-Za-z][A-Za-z0-9+.-]*:\/\//, '');
	rest = split(rest, /[\/?#]/)[0] || '';
	rest = replace(rest, /^.*@/, '');
	let bracket = match(rest, /^\[([^]]+)\]/);
	return lc(bracket != null ? bracket[1] : replace(rest, /:[0-9]*$/, ''));
}

function zeroId(id) {
	return type(id) == 'string' && match(lc(id), /^0{8}-0{4}-0{4}-0{4}-0{8}[0-9a-f]{4}$/) != null;
}

function placeholderNode(server, host) {
	let id = server.protocol == 'hysteria2' ? server.password : server.uuid;
	let address = lc(replace(server.address || '', /^\[|\]$/g, ''));
	return zeroId(id) || (host != '' && address == host && server.security == 'none');
}

function placeholderVerdict(servers, url) {
	let host = urlHost(url), all = length(servers) > 0, hint = false;
	for (let s in servers) {
		if (!placeholderNode(s, host)) all = false;
		if (match(s.tag || '', /hwid/i) != null) hint = true;
	}
	return { placeholder: all, hwid: all && hint };
}

export { urlHost, placeholderVerdict };
