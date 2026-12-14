import { readfile, lsdir } from 'fs';
import { deviceHwid } from './hwid.uc';
import { deviceHeaders } from './device-headers.uc';
import { sha256Hex } from './sha256.uc';

function subHwidRuntime(sh, net) {
	return {
		deviceHwid: function() {
			return deviceHwid({ readfile: readfile, lsdir: lsdir, sha256: function(text) { return sha256Hex(sh, text); } });
		},
		fetchSubscription: function(url, hwid) {
			return net.fetchSubscription(url, hwid != null ? { 'x-hwid': hwid, ...deviceHeaders(readfile) } : {});
		},
	};
}

export { subHwidRuntime };
