import { access } from 'fs';
import { ownerStore } from './owner-store.uc';
import { captureStore } from './capture-store.uc';
import { captureUrl, capturePrefixed } from '../lib/capture-url.uc';

const PLUGIN = '/usr/lib/uhttpd_ucode.so';
const HANDLER = '/usr/share/monkey-business/capture.uc';

function ownerRuntime(freshCursor, deps) {
	deps = deps || {};
	let owners = deps.owners || ownerStore(), captures = deps.captures || captureStore();
	let exists = deps.exists || function(path) { return access(path) == true; };
	return {
		saveOwner: function(id, profile) { return owners.save(id, profile); },
		removeOwner: function(id) { owners.remove(id); },
		ownerSubs: function() { return owners.subs(); },
		captures: captures,
		captureAvailable: function() {
			return exists(PLUGIN) && exists(HANDLER) &&
				capturePrefixed(freshCursor().get('uhttpd', 'mb_capture', 'ucode_prefix'), HANDLER);
		},
		captureUrl: function(token) {
			let cursor = freshCursor();
			return captureUrl(cursor.get('network', 'lan', 'ipaddr'), cursor.get('uhttpd', 'mb_capture', 'listen_http'), token);
		},
	};
}

export { ownerRuntime };
