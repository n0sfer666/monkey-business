import { test, assertEq, run } from "../harness.uc";
import { ownerMode, ownerIdentity } from "../../src/rpcd/sub-identity.uc";

const PUBLIC = "https://sub.example.net/a";
const PAIRS = [ [ "x-hwid", "ABCDEFGHIJ" ] ];

function ctx(profile) {
	return { loadOwner: function(id) { return id == "a" ? profile : null; } };
}

test("selection table: only send_hwid=1 + owner is the owner path", function() {
	assertEq(ownerMode({ send_hwid: "1", hwid_identity: "owner" }), true);
	for (let s in [ { send_hwid: "1" }, { send_hwid: "1", hwid_identity: "router" }, { send_hwid: "0", hwid_identity: "owner" },
		{ hwid_identity: "owner" }, {} ])
		assertEq(ownerIdentity(ctx({ headers: PAIRS }), "a", s, PUBLIC, false), null);
});

test("owner path: profile headers, missing profile, dev guard", function() {
	let s = { send_hwid: "1", hwid_identity: "owner" };
	assertEq(ownerIdentity(ctx({ headers: PAIRS }), "a", s, PUBLIC, false), { headers: PAIRS });
	assertEq(ownerIdentity(ctx(null), "a", s, PUBLIC, false), { error: "owner_profile_missing" });
	assertEq(ownerIdentity(ctx({ headers: PAIRS }), "a", s, PUBLIC, true), { error: "owner_dev" });
	for (let url in [ "https://10.0.2.2:8443/x", "https://192.168.1.5/x", "https://[fd00::1]/x" ])
		assertEq(ownerIdentity(ctx({ headers: PAIRS }), "a", s, url, true), { headers: PAIRS });
	assertEq(ownerIdentity(ctx({ headers: PAIRS }), "a", s, "https://10.0.2.2.example.net/x", true), { error: "owner_dev" });
});

exit(run());
