import { readfile, lsdir } from 'fs';
import { deviceHwid } from './hwid.uc';
import { deviceHeaders, userAgent } from './device-headers.uc';
import { sha256Hex } from './sha256.uc';
import { ownerStore } from './owner-store.uc';

function subHwidRuntime(sh, net, owners) {
	owners = owners || ownerStore();
	function hwid() {
		return deviceHwid({ readfile: readfile, lsdir: lsdir, sha256: function(text) { return sha256Hex(sh, text); } });
	}
	return {
		deviceHwid: hwid,
		routerHeaders: function() {
			let id = hwid(), device = deviceHeaders(readfile), pairs = id != null ? [ [ 'x-hwid', id ] ] : [];
			for (let name in device)
				push(pairs, [ name, device[name] ]);
			push(pairs, [ 'user-agent', userAgent() ]);
			return { headers: pairs, hwid_available: id != null };
		},
		fetchSubscription: function(url, hwid) {
			return net.fetchSubscription(url, hwid != null ? { 'x-hwid': hwid, ...deviceHeaders(readfile) } : {});
		},
		fetchOwnerSubscription: function(url, pairs) {
			return net.fetchOwnerSubscription(url, pairs);
		},
		loadOwner: function(id) {
			return owners.load(id);
		},
	};
}

export { subHwidRuntime };
