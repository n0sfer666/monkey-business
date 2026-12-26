import { test, assertEq, run } from "../harness.uc";
import { sanitize, userAgent, deviceHeaders } from "../../src/runtime/device-headers.uc";
import { VERSION } from "../../src/runtime/version.uc";

function files(map) {
	return function(path) { return map[path]; };
}

test("os, release and model come from openwrt_release and sysinfo", function() {
	let release = "DISTRIB_ID='ImmortalWrt'\nDISTRIB_RELEASE='25.12.1'\nDISTRIB_TARGET='rockchip/armv8'\n";
	assertEq(deviceHeaders(files({ "/etc/openwrt_release": release, "/tmp/sysinfo/model": "FriendlyElec NanoPi R2S Plus\n" })),
		{ "x-device-os": "ImmortalWrt", "x-ver-os": "25.12.1", "x-device-model": "FriendlyElec NanoPi R2S Plus" });
	assertEq(deviceHeaders(files({ "/etc/openwrt_release": 'DISTRIB_ID="OpenWrt"\nDISTRIB_RELEASE=24.10.0\n' })),
		{ "x-device-os": "OpenWrt", "x-ver-os": "24.10.0" });
});

test("missing files yield no headers instead of empty ones", function() {
	assertEq(deviceHeaders(files({})), {});
});

test("values are printable ASCII and at most 128 chars", function() {
	assertEq(sanitize("Model\r\nX-Evil: 1\t\x7fМодель"), "ModelX-Evil: 1");
	assertEq(length(sanitize(sprintf("%0200d", 7))), 128);
	assertEq(sanitize(null), "");
	let headers = deviceHeaders(files({ "/tmp/sysinfo/model": "R2S\nx-hwid: forged" }));
	assertEq(headers, { "x-device-model": "R2Sx-hwid: forged" });
});

test("User-Agent is monkey-business/<version>", function() {
	assertEq(userAgent(), "monkey-business/" + VERSION);
	assertEq(match(VERSION, /^[0-9]+\.[0-9]+\.[0-9]+$/) != null, true);
});

exit(run());
