function list(value) {
	return type(value) == 'array' ? value : [ value ];
}

function lanAddress(value) {
	let v = list(value)[0];
	if (type(v) != 'string')
		return null;
	let ip = split(v, '/')[0], parts = iptoarr(ip);
	return parts != null && length(parts) == 4 ? ip : null;
}

function listenPort(value) {
	for (let l in list(value)) {
		let m = match(type(l) == 'string' ? l : '', /^[0-9.]+:([0-9]{1,5})$/);
		if (m != null && int(m[1]) > 0 && int(m[1]) < 65536)
			return int(m[1]);
	}
	return null;
}

function captureUrl(lanIp, listen, token) {
	let ip = lanAddress(lanIp), port = listenPort(listen);
	if (ip == null || port == null)
		return null;
	return 'http://' + ip + (port == 80 ? '' : ':' + port) + '/mb-capture/' + token;
}

function capturePrefixed(prefixes, handler) {
	for (let p in list(prefixes))
		if (p == '/mb-capture=' + handler)
			return true;
	return false;
}

export { captureUrl, capturePrefixed };
