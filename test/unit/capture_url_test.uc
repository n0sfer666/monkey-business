import { test, assertEq, run } from "../harness.uc";
import { captureUrl, capturePrefixed } from "../../src/lib/capture-url.uc";

const T = "0123456789abcdef0123456789abcdef";

test("URL from the LAN address and the instance port", function() {
	assertEq(captureUrl("192.168.1.1", [ "0.0.0.0:8099", "[::]:8099" ], T), "http://192.168.1.1:8099/mb-capture/" + T);
	assertEq(captureUrl("192.168.2.1/24", "0.0.0.0:80", T), "http://192.168.2.1/mb-capture/" + T);
	assertEq(captureUrl([ "10.0.0.1/8", "192.168.1.1/24" ], [ "0.0.0.0:8099" ], T), "http://10.0.0.1:8099/mb-capture/" + T);
	assertEq(captureUrl(null, [ "0.0.0.0:8099" ], T), null);
	assertEq(captureUrl("fd00::1", [ "0.0.0.0:8099" ], T), null);
	assertEq(captureUrl("192.168.1.1", [ "[::]:8099" ], T), null);
	assertEq(captureUrl("192.168.1.1", null, T), null);
});

test("prefix registration is matched exactly", function() {
	let h = "/usr/share/monkey-business/capture.uc";
	assertEq(capturePrefixed([ "/mb-capture=" + h ], h), true);
	assertEq(capturePrefixed("/mb-capture=" + h, h), true);
	assertEq(capturePrefixed([ "/other=" + h ], h), false);
	assertEq(capturePrefixed(null, h), false);
});

exit(run());
