import { test, assert, assertEq, run } from "../harness.uc";
import { lstat, readfile, writefile, unlink, rmdir, lsdir, mkdir, chmod } from "fs";
import { ownerStore } from "../../src/runtime/owner-store.uc";
import { nonce } from "../../src/runtime/private-store.uc";

const BASE = "/tmp/mb-owner-test-" + nonce();
const DIR = BASE + "/owner";
const HWID = "270DD26E-1A2B-4C3D-9E8F-0123456789AB";

function profile(extra) {
	return { v: 1, source: "capture", saved_at: 1766668980, captured_at: 1766668950,
		headers: [["user-agent", "Happ/3.13.0"], ["x-hwid", HWID]], ...(extra || {}) };
}

mkdir(BASE, 0o755);
let store = ownerStore(DIR);

test("save creates a 0700 directory and a 0600 file and load returns the normalized profile", function() {
	assertEq(store.save("cfg0a1b2c", profile({ headers: [["User-Agent", " Happ/3.13.0"], ["x-hwid", HWID]] })), profile());
	assertEq(lstat(DIR).mode & 0o777, 0o700);
	assertEq(lstat(DIR + "/cfg0a1b2c.json").mode & 0o777, 0o600);
	assertEq(store.load("cfg0a1b2c"), profile());
	assertEq(store.subs(), ["cfg0a1b2c"]);
});

test("an invalid section id is refused on every operation", function() {
	for (let sub in ["../etc", "a.b", "", "x/y", null, replace(sprintf("%065d", 0), /0/g, "a")]) {
		assertEq(store.save(sub, profile()), null, sprintf("%J", sub));
		assertEq(store.load(sub), null);
	}
	assertEq(lsdir(DIR), ["cfg0a1b2c.json"]);
});

test("an invalid profile is not written", function() {
	assertEq(store.save("s2", profile({ headers: [["host", "x"], ["x-hwid", HWID]] })), null);
	assertEq(store.save("s2", profile({ source: "other" })), null);
	assertEq(store.save("s2", profile({ v: 2 })), null);
	assertEq(store.load("s2"), null);
});

test("a broken or rule-breaking file means no profile and stays on disk", function() {
	writefile(DIR + "/s3.json", "{not json");
	chmod(DIR + "/s3.json", 0o600);
	assertEq(store.load("s3"), null);
	writefile(DIR + "/s4.json", sprintf("%J", profile({ headers: [["x-device-os", "iOS"]] })));
	chmod(DIR + "/s4.json", 0o600);
	assertEq(store.load("s4"), null);
	assert(lstat(DIR + "/s3.json") != null && lstat(DIR + "/s4.json") != null);
});

test("a world-readable file is not trusted", function() {
	writefile(DIR + "/s5.json", sprintf("%J", profile()));
	chmod(DIR + "/s5.json", 0o644);
	assertEq(store.load("s5"), null);
});

test("remove deletes the file only for a valid id", function() {
	store.remove("../owner/cfg0a1b2c");
	assert(lstat(DIR + "/cfg0a1b2c.json") != null);
	store.remove("cfg0a1b2c");
	assertEq(lstat(DIR + "/cfg0a1b2c.json"), null);
	assertEq(store.load("cfg0a1b2c"), null);
});

let result = run();
for (let f in (lsdir(DIR) || [])) unlink(DIR + "/" + f);
rmdir(DIR); rmdir(BASE);
exit(result);
