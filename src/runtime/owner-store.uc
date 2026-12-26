import { unlink, lsdir } from 'fs';
import { privateDirectory, atomicPrivate, privateJson } from './private-store.uc';
import { validateHeaders } from '../lib/owner-headers.uc';
import { CONF_DIR } from './paths.uc';

const LIMIT = 65536;

function validSub(sub) {
	return type(sub) == 'string' && match(sub, /^[A-Za-z0-9_]{1,64}$/) != null;
}

function stamp(value) {
	return type(value) == 'int' && value >= 0 ? value : null;
}

function normalProfile(raw) {
	if (type(raw) != 'object' || raw.v != 1 || (raw.source != 'capture' && raw.source != 'manual'))
		return null;
	let checked = validateHeaders(raw.headers);
	if (checked.error != null)
		return null;
	return { v: 1, source: raw.source, saved_at: stamp(raw.saved_at), captured_at: stamp(raw.captured_at),
		headers: checked.headers };
}

function ownerStore(dir) {
	let root = dir || CONF_DIR + '/owner';
	function path(sub) { return root + '/' + sub + '.json'; }
	return {
		load: function(sub) {
			return validSub(sub) ? normalProfile(privateJson(path(sub), LIMIT)) : null;
		},
		save: function(sub, profile) {
			let normal = normalProfile(profile);
			if (!validSub(sub) || normal == null || !privateDirectory(root))
				return null;
			return atomicPrivate(path(sub), sprintf('%J', normal)) ? normal : null;
		},
		remove: function(sub) {
			if (validSub(sub))
				unlink(path(sub));
		},
		subs: function() {
			let out = [];
			for (let name in (lsdir(root) || [])) {
				let m = match(name, /^([A-Za-z0-9_]{1,64})\.json$/);
				if (m != null)
					push(out, m[1]);
			}
			return out;
		},
	};
}

export { ownerStore, validSub };
