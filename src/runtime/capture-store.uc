import { unlink, lsdir, open } from 'fs';
import { privateDirectory, atomicPrivate, privateJson, nonce } from './private-store.uc';

const TTL = 600;
const LIMIT = 4;

function validToken(token) {
	return type(token) == 'string' && match(token, /^[0-9a-f]{32}$/) != null;
}

function captureStore(dir) {
	let root = dir || '/tmp/mb-capture';
	function path(token) { return root + '/' + token + '.json'; }
	function read(token) {
		if (!validToken(token))
			return null;
		let r = privateJson(path(token), 65536);
		return type(r) == 'object' && type(r.sub) == 'string' && type(r.expires) == 'int' ? r : null;
	}
	let depth = 0;
	function locked(fn) {
		if (depth > 0)
			return fn();
		let f = open(root + '.lock', 'ae', 0o600), out = null, err = null;
		if (f == null)
			die('capture lock unavailable');
		try {
			f.lock('x');
			depth++;
			out = fn();
		} catch (e) {
			err = e;
		}
		depth = 0;
		f.lock('u');
		f.close();
		if (err != null)
			die(err);
		return out;
	}
	function remove(token) {
		if (validToken(token))
			locked(function() { unlink(path(token)); });
	}
	function sweep(now) {
		let live = [];
		for (let name in (lsdir(root) || [])) {
			let m = match(name, /^([0-9a-f]{32})\.json$/);
			if (m == null)
				continue;
			let r = read(m[1]);
			if (r == null || r.expires <= now)
				remove(m[1]);
			else
				push(live, { token: m[1], record: r });
		}
		return live;
	}
	return {
		read: read,
		remove: remove,
		locked: locked,
		sweep: sweep,
		write: function(token, record) {
			return validToken(token) && privateDirectory(root) && atomicPrivate(path(token), sprintf('%J', record));
		},
		removeWhere: function(drop, now) {
			for (let e in sweep(now))
				if (drop(e.record.sub))
					remove(e.token);
		},
		start: function(sub, now) {
			if (!privateDirectory(root))
				return { error: 'capture_unavailable' };
			let others = filter(sweep(now), function(e) {
				if (e.record.sub != sub)
					return true;
				remove(e.token);
				return false;
			});
			if (length(others) >= LIMIT)
				return { error: 'capture_busy' };
			let token = nonce(), record = { sub: sub, created: now, expires: now + TTL, state: 'waiting', reject: null,
				headers: null, dropped: [], captured_at: null };
			return atomicPrivate(path(token), sprintf('%J', record)) ? { token: token, record: record } : { error: 'capture_unavailable' };
		},
	};
}

export { TTL, captureStore, validToken };
