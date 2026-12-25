import { readfile, lsdir } from 'fs';
import { deviceHwid } from './hwid.uc';
import { deviceHeaders } from './device-headers.uc';
import { sha256Hex } from './sha256.uc';
import { ownerStore } from './owner-store.uc';

function subHwidRuntime(sh, net, owners) {
	owners = owners || ownerStore();
	return {
		deviceHwid: function() {
			return deviceHwid({ readfile: readfile, lsdir: lsdir, sha256: function(text) { return sha256Hex(sh, text); } });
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
