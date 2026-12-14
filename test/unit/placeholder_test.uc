import { test, assertEq, run } from "../harness.uc";
import { readfile } from "fs";
import { parse } from "../../src/parser/subscription.uc";
import { urlHost, placeholderVerdict } from "../../src/parser/placeholder.uc";

const URL = "https://sub.example.net/api/sub/token123";
const XCONNECT = readfile("test/fixtures/sub_hwid_placeholder.txt");

function vless(id, host, security, tag) {
	return sprintf("vless://%s@%s:443?encryption=none&security=%s&type=tcp&sni=x#%s", id, host, security, tag);
}

function verdict(body, url) {
	return placeholderVerdict(parse(body).servers, url || URL);
}

test("live xConnect form without HWID: placeholders with an HWID hint", function() {
	assertEq(length(parse(XCONNECT).servers), 4);
	assertEq(verdict(XCONNECT), { placeholder: true, hwid: true });
});

test("zero UUID alone marks a placeholder, the hint is the HWID word in a remark", function() {
	assertEq(verdict(vless("00000000-0000-0000-0000-00000000000a", "1.2.3.4", "reality", "Support")), { placeholder: true, hwid: false });
	assertEq(verdict(vless("00000000-0000-0000-0000-000000000001", "1.2.3.4", "tls", "send%20hwid")), { placeholder: true, hwid: true });
});

test("subscription host with security=none marks a placeholder", function() {
	assertEq(verdict(vless("11111111-2222-3333-4444-555555555555", "SUB.example.net", "none", "a")), { placeholder: true, hwid: false });
	assertEq(verdict(vless("11111111-2222-3333-4444-555555555555", "sub.example.net", "reality", "a")), { placeholder: false, hwid: false });
});

test("real servers are not placeholders even with HWID in a remark", function() {
	let body = vless("11111111-2222-3333-4444-555555555555", "nl.example.net", "reality", "HWID%20ok") + "\n" +
		vless("00000000-0000-0000-0000-000000000001", "sub.example.net", "none", "HWID");
	assertEq(verdict(body), { placeholder: false, hwid: false });
});

test("hysteria2 with a zero password is a placeholder", function() {
	assertEq(verdict("hysteria2://00000000-0000-0000-0000-000000000001@1.2.3.4:443?sni=x#HWID"), { placeholder: true, hwid: true });
});

test("empty list is not a placeholder", function() {
	assertEq(placeholderVerdict([], URL), { placeholder: false, hwid: false });
});

test("subscription host: userinfo, port, IPv6 and case", function() {
	assertEq(urlHost("https://u:p@Sub.Example.NET:8443/x?y#z"), "sub.example.net");
	assertEq(urlHost("https://[2001:db8::1]:443/sub"), "2001:db8::1");
	assertEq(urlHost("https://panel.example.net"), "panel.example.net");
	assertEq(urlHost(null), "");
});

exit(run());
