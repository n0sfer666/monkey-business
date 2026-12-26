import { mkdir, lsdir, unlink, rmdir } from "fs";
import { ownerStore } from "../src/runtime/owner-store.uc";
import { captureStore } from "../src/runtime/capture-store.uc";
import { nonce } from "../src/runtime/private-store.uc";

const NOW = 1766668800;
const HWID = "270DD26E-1A2B-4C3D-9E8F-0123456789AB";
const PAIRS = [ [ "user-agent", "Happ/3.13.0" ], [ "x-hwid", HWID ] ];

function ownerWorld(subs) {
	let base = "/tmp/mb-owner-rpc-" + nonce();
	mkdir(base, 0o755);
	let owners = ownerStore(base + "/owner"), captures = captureStore(base + "/capture");
	let st = { subs: subs, clock: NOW, writes: [], available: true, url: "http://192.168.1.1:8099/mb-capture/", failWrite: false, base: base };
	st.ctx = {
		getSubscription: function(id) { return st.subs[id]; },
		getSubscriptions: function() { return map(keys(st.subs), function(k) { return { ".name": k, ...st.subs[k] }; }); },
		getGlobal: function() { return st.global || {}; },
		now: function() { return st.clock; },
		routerHeaders: function() { return { headers: [ [ "user-agent", "monkey-business/x" ] ], hwid_available: false }; },
		loadOwner: function(id) { return owners.load(id); },
		saveOwner: function(id, p) { return owners.save(id, p); },
		removeOwner: function(id) { owners.remove(id); },
		ownerSubs: function() { return owners.subs(); },
		captures: captures,
		captureAvailable: function() { return st.available; },
		captureUrl: function(token) { return st.url != null ? st.url + token : null; },
		setSubOptions: function(id, options) {
			push(st.writes, [ id, options ]);
			if (st.failWrite || st.subs[id] == null)
				return false;
			for (let k in options)
				st.subs[id][k] = options[k];
			return true;
		},
	};
	st.cleanup = function() {
		for (let d in [ "owner", "capture" ]) {
			for (let f in (lsdir(base + "/" + d) || []))
				unlink(base + "/" + d + "/" + f);
			rmdir(base + "/" + d);
		}
		unlink(base + "/capture.lock");
		rmdir(base);
	};
	return st;
}

export { NOW, HWID, PAIRS, ownerWorld };
