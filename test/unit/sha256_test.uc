import { test, assert, assertEq, run } from "../harness.uc";
import { readfile } from "fs";
import { sha256Hex } from "../../src/runtime/sha256.uc";
import * as sh from "../../src/runtime/shell.uc";

const SERIAL = "7b4e1234abcd9686";

test("digest matches sha256sum and the value never reaches argv", function() {
	let cmds = [];
	let spy = { runCapture: function(cmd) {
		push(cmds, cmd);
		assert(index(cmd, SERIAL) < 0, "serial leaked into argv");
		let file = match(cmd, /< ([^ ]+)/)[1];
		assertEq(readfile(file), "monkey-business:" + SERIAL);
		return sh.runCapture(cmd);
	} };
	assertEq(sha256Hex(spy, "monkey-business:" + SERIAL), "9c37dd29b3bfeee64ba309789f325e8af0f55cef5c3414f5f8a325299f437e3b");
	assertEq(length(cmds), 1);
	assertEq(readfile(match(cmds[0], /< ([^ ]+)/)[1]), null);
});

test("failing sha256sum -> null", function() {
	assertEq(sha256Hex({ runCapture: function() { return { ok: false, out: "" }; } }, "x"), null);
	assertEq(sha256Hex({ runCapture: function() { return { ok: true, out: "not-a-digest\n" }; } }, "x"), null);
});

exit(run());
