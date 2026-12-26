import { test, assertEq, run } from "../harness.uc";
import { ownerRuntime } from "../../src/runtime/owner-runtime.uc";

const H = "/usr/share/monkey-business/capture.uc";

const SERVING = {
	instance1: { running: true, command: [ "/usr/sbin/uhttpd", "-f", "-h", "/www", "-p", "0.0.0.0:80" ] },
	instance2: { running: true, command: [ "/usr/sbin/uhttpd", "-f", "-o", "/mb-capture", "-O", H, "-p", "0.0.0.0:8099" ] },
};

function runtime(conf, files, instances) {
	let cursor = { get: function(c, s, o) { return ((conf[c] || {})[s] || {})[o]; } };
	return ownerRuntime(function() { return cursor; },
		{ owners: {}, captures: {}, exists: function(p) { return files[p] == true; },
			instances: function() { return instances == null ? SERVING : instances; } });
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

test("capture is available only while procd runs an instance serving our handler", function() {
	let crashed = { ...SERVING, instance2: { ...SERVING.instance2, running: false } };
	assertEq(runtime(CONF, FILES, crashed).captureAvailable(), false);
	assertEq(runtime(CONF, FILES, { instance1: SERVING.instance1 }).captureAvailable(), false);
	assertEq(runtime(CONF, FILES, {}).captureAvailable(), false);
	assertEq(runtime(CONF, FILES, "garbage").captureAvailable(), false);
	assertEq(runtime(CONF, FILES, { instance2: { running: true } }).captureAvailable(), false);
	assertEq(runtime(CONF, FILES, { instance2: { running: true, command: [ "-O" ] } }).captureAvailable(), false);
});

test("capture URL comes from network.lan and the instance listen port", function() {
	let t = "0123456789abcdef0123456789abcdef";
	assertEq(runtime(CONF, FILES).captureUrl(t), "http://192.168.1.1:8099/mb-capture/" + t);
	assertEq(runtime({ uhttpd: CONF.uhttpd }, FILES).captureUrl(t), null);
});

exit(run());
