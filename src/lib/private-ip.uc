function v4Private(a) {
	return a[0] == 10 || a[0] == 127 || (a[0] == 172 && a[1] >= 16 && a[1] <= 31) || (a[0] == 192 && a[1] == 168);
}

function v6Private(a) {
	let prefix = 0;
	for (let i = 0; i < 10; i++) prefix |= a[i];
	if (prefix == 0 && a[10] == 255 && a[11] == 255)
		return v4Private(slice(a, 12));
	if (prefix == 0 && a[10] == 0 && a[11] == 0 && a[12] == 0 && a[13] == 0 && a[14] == 0 && a[15] == 1)
		return true;
	return (a[0] & 0xfe) == 0xfc || (a[0] == 0xfe && (a[1] & 0xc0) == 0x80);
}

function privateAddress(addr) {
	if (type(addr) != 'string')
		return false;
	let bare = replace(replace(addr, /^\[|\]$/g, ''), /%.*$/, '');
	let a = iptoarr(bare);
	if (type(a) != 'array')
		return false;
	return length(a) == 4 ? v4Private(a) : v6Private(a);
}

function urlHost(url) {
	let m = match(type(url) == 'string' ? url : '', /^[a-z]+:\/\/([^\/?#]*)/i);
	if (m == null)
		return null;
	let authority = replace(m[1], /^.*@/, '');
	let v6 = match(authority, /^\[([^\]]+)\]/);
	return v6 != null ? v6[1] : replace(authority, /:[0-9]*$/, '');
}

export { privateAddress, urlHost };
