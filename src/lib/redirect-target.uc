const MAX_REDIRECTS = 5;

function origin(url) {
	let m = type(url) == 'string' ? match(url, /^(https:\/\/[^\/?#]+)/i) : null;
	return m != null ? m[1] : null;
}

function sameHostRedirect(url, location) {
	let from = origin(url);
	if (from == null || type(location) != 'string' || location == '')
		return null;
	let next = (substr(location, 0, 1) == '/' && substr(location, 0, 2) != '//') ? from + location : location;
	let to = origin(next);
	return (to != null && lc(to) == lc(from)) ? next : null;
}

export { MAX_REDIRECTS, sameHostRedirect };
