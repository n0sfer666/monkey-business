import { access } from 'fs';
import { ownerStore } from './owner-store.uc';
import { captureStore } from './capture-store.uc';
import { captureUrl, capturePrefixed } from '../lib/capture-url.uc';
import { runBounded } from './shell.uc';

const PLUGIN = '/usr/lib/uhttpd_ucode.so';
const HANDLER = '/usr/share/monkey-business/capture.uc';

function uhttpdInstances() {
	let result = runBounded('ubus -t 1 call service list \'{"name":"uhttpd"}\' 2>/dev/null', 65536);
	try { return result.ok ? json(result.out)?.uhttpd?.instances : null; }
	catch (e) { return null; }
}

function serving(instances) {
	for (let name, inst in (type(instances) == 'object' ? instances : {})) {
		let cmd = type(inst?.command) == 'array' ? inst.command : [];
		if (inst?.running === true)
			for (let i = 0; i < length(cmd) - 1; i++)
				if (cmd[i] == '-O' && cmd[i + 1] == HANDLER)
					return true;
	}
	return false;
}

function ownerRuntime(freshCursor, deps) {
	deps = deps || {};
	let owners = deps.owners || ownerStore(), captures = deps.captures || captureStore();
	let exists = deps.exists || function(path) { return access(path) == true; };
	let instances = deps.instances || uhttpdInstances;
	return {
		saveOwner: function(id, profile) { return owners.save(id, profile); },
		removeOwner: function(id) { owners.remove(id); },
		ownerSubs: function() { return owners.subs(); },
		captures: captures,
		captureAvailable: function() {
			return exists(PLUGIN) && exists(HANDLER) &&
				capturePrefixed(freshCursor().get('uhttpd', 'mb_capture', 'ucode_prefix'), HANDLER) &&
				serving(instances());
		},
		captureUrl: function(token) {
			let cursor = freshCursor();
			return captureUrl(cursor.get('network', 'lan', 'ipaddr'), cursor.get('uhttpd', 'mb_capture', 'listen_http'), token);
		},
	};
}

export { ownerRuntime };
