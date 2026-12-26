import { test, assert, assertEq, run } from "../harness.uc";
import { lstat, lsdir, unlink, rmdir, writefile, chmod } from "fs";
import { captureStore, TTL } from "../../src/runtime/capture-store.uc";
import { nonce } from "../../src/runtime/private-store.uc";

const DIR = "/tmp/mb-capture-test-" + nonce();
const NOW = 1766668800;

function clear() {
	for (let f in (lsdir(DIR) || [])) unlink(DIR + "/" + f);
}

let store = captureStore(DIR);

test("start writes a waiting 0600 record in a 0700 directory with a 600s TTL", function() {
	clear();
	let s = store.start("cfg1", NOW);
	assert(match(s.token, /^[0-9a-f]{32}$/) != null, s.token);
	assertEq(s.record, { sub: "cfg1", created: NOW, expires: NOW + 600, state: "waiting", reject: null, headers: null,
		dropped: [], captured_at: null });
	assertEq(TTL, 600);
	assertEq(lstat(DIR).mode & 0o777, 0o700);
	assertEq(lstat(DIR + "/" + s.token + ".json").mode & 0o777, 0o600);
	assertEq(store.read(s.token), s.record);
});

test("a new start for the same subscription replaces its previous token", function() {
	clear();
	let a = store.start("cfg1", NOW), b = store.start("cfg1", NOW + 1);
	assertEq(store.read(a.token), null);
	assertEq(store.read(b.token).sub, "cfg1");
	assertEq(length(lsdir(DIR)), 1);
});

test("at most four live tokens; the fifth subscription gets capture_busy", function() {
	clear();
	for (let i = 1; i <= 4; i++) assert(store.start("cfg" + i, NOW).token != null);
	assertEq(store.start("cfg5", NOW), { error: "capture_busy" });
	assert(store.start("cfg2", NOW).token != null, "restarting an existing one is not extra");
});

test("expired records free their slot and are swept from disk", function() {
	clear();
	let old = store.start("cfg1", NOW);
	for (let i = 2; i <= 4; i++) store.start("cfg" + i, NOW + 300);
	assert(store.start("cfg5", NOW + TTL).token != null);
	assertEq(lstat(DIR + "/" + old.token + ".json"), null);
	assertEq(length(store.sweep(NOW + TTL + TTL)), 0);
	assertEq(lsdir(DIR), []);
});

test("broken and foreign files are swept, temp files of other writers are left", function() {
	clear();
	writefile(DIR + "/" + "a" + substr(nonce(), 1) + ".json", "{bad");
	writefile(DIR + "/.new-x", "{}");
	store.sweep(NOW);
	assertEq(lsdir(DIR), [".new-x"]);
});

test("write, read and remove reject malformed tokens", function() {
	clear();
	let s = store.start("cfg1", NOW);
	assert(store.write(s.token, { ...s.record, state: "captured" }));
	assertEq(store.read(s.token).state, "captured");
	assert(!store.write("../x", s.record));
	assertEq(store.read("../" + s.token), null);
	store.remove("zz");
	store.remove(s.token);
	assertEq(store.read(s.token), null);
});

test("removeWhere drops live tokens of the chosen subscriptions only", function() {
	clear();
	let a = store.start("gone", NOW), b = store.start("kept", NOW);
	store.removeWhere(function(sub) { return sub == "gone"; }, NOW);
	assertEq([store.read(a.token), store.read(b.token)?.sub], [null, "kept"]);
});

test("the lock is reentrant: remove inside locked does not hang, the lock file is not truncated to a new inode", function() {
	clear();
	let t = store.start("sub_a", NOW);
	store.locked(function() { return 0; });
	let ino = lstat(DIR + ".lock").inode;
	assertEq(store.locked(function() { store.remove(t.token); return store.locked(function() { return 7; }); }), 7);
	assertEq(store.read(t.token), null);
	assertEq(lstat(DIR + ".lock").inode, ino);
	assertEq(lstat(DIR + ".lock").perm.other_read, false);
});

let result = run();
clear(); rmdir(DIR); unlink(DIR + '.lock');
exit(result);
