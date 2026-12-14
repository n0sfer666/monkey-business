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

exit(run());
