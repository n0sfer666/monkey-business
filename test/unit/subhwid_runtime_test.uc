import { test, assert, assertEq, run } from "../harness.uc";
import { subHwidRuntime } from "../../src/runtime/sub-hwid.uc";

const URL = "https://sub.example.net/api/sub/a";
const HWID = "0123456789abcdef0123456789abcdef";

function spyNet(seen) {
	return { fetchSubscription: function(url, headers) { push(seen, { url: url, headers: headers }); return { status: 200 }; } };
}

test("without an HWID no device header leaves", function() {
	let seen = [];
	assertEq(subHwidRuntime(null, spyNet(seen)).fetchSubscription(URL, null), { status: 200 });
	assertEq(seen, [ { url: URL, headers: {} } ]);
});

test("with an HWID x-hwid goes together with the x-device-* headers only", function() {
	let seen = [];
	subHwidRuntime(null, spyNet(seen)).fetchSubscription(URL, HWID);
	assertEq(seen[0].headers["x-hwid"], HWID);
	for (let k in keys(seen[0].headers))
		assert(k == "x-hwid" || k == "x-ver-os" || match(k, /^x-device-/) != null, "unexpected header " + k);
});

test("owner fetch passes the profile pairs through untouched, profiles come from the store", function() {
	let seen = [], pairs = [ [ "x-hwid", "ABCDEFGHIJ" ], [ "user-agent", "Happ/1" ] ];
	let net = { fetchOwnerSubscription: function(url, p) { push(seen, { url: url, pairs: p }); return { status: 200 }; } };
	let rt = subHwidRuntime(null, net, { load: function(id) { return id == "a" ? { headers: pairs } : null; } });
	assertEq(rt.fetchOwnerSubscription(URL, pairs), { status: 200 });
	assertEq(seen, [ { url: URL, pairs: pairs } ]);
	assertEq(rt.loadOwner("a"), { headers: pairs });
	assertEq(rt.loadOwner("b"), null);
});

test("router headers list what the router path sends: x-hwid, x-device-*, our user-agent last", function() {
	let r = subHwidRuntime(null, {}, {}).routerHeaders();
	let names = map(r.headers, function(p) { return p[0]; });
	assertEq(names[length(names) - 1], "user-agent");
	assertEq(r.hwid_available, names[0] == "x-hwid");
	for (let n in names)
		assertEq(n == "x-hwid" || n == "x-ver-os" || n == "user-agent" || match(n, /^x-device-/) != null, true);
});

exit(run());
