import { test, assertEq, run } from "../harness.uc";
import { ownerRuntime } from "../../src/runtime/owner-runtime.uc";

const H = "/usr/share/monkey-business/capture.uc";

function runtime(conf, files) {
	let cursor = { get: function(c, s, o) { return ((conf[c] || {})[s] || {})[o]; } };
	return ownerRuntime(function() { return cursor; },
		{ owners: {}, captures: {}, exists: function(p) { return files[p] == true; } });
}

const FILES = { "/usr/lib/uhttpd_ucode.so": true, [H]: true };
const CONF = {
	uhttpd: { mb_capture: { ucode_prefix: [ "/mb-capture=" + H ], listen_http: [ "0.0.0.0:8099", "[::]:8099" ] } },
	network: { lan: { ipaddr: "192.168.1.1/24" } },
};

test("capture is available only with the plugin, the handler and our prefix registered", function() {
	assertEq(runtime(CONF, FILES).captureAvailable(), true);
	assertEq(runtime(CONF, { [H]: true }).captureAvailable(), false);
	assertEq(runtime(CONF, { "/usr/lib/uhttpd_ucode.so": true }).captureAvailable(), false);
	assertEq(runtime({ network: CONF.network }, FILES).captureAvailable(), false);
});

test("capture URL comes from network.lan and the instance listen port", function() {
	let t = "0123456789abcdef0123456789abcdef";
	assertEq(runtime(CONF, FILES).captureUrl(t), "http://192.168.1.1:8099/mb-capture/" + t);
	assertEq(runtime({ uhttpd: CONF.uhttpd }, FILES).captureUrl(t), null);
});

exit(run());
