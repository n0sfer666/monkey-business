import { test, assertEq, run } from "../harness.uc";
import { subStoreRuntime } from "../../src/runtime/sub-store.uc";

const URL = "https://sub.example.net/api/sub/a";

function fake(sections, busy) {
	let st = { sections: sections, commits: 0, refreshed: 0 };
	let cursor = {
		get: function(conf, id, opt) {
			let s = st.sections[id];
			return s == null ? null : (opt == null ? s[".type"] : s[opt]);
		},
		set: function(conf, id, opt, v) { st.sections[id][opt] = v; },
		delete: function(conf, id, opt) { delete st.sections[id][opt]; },
		commit: function() { st.commits++; return true; },
	};
	let ctx = {
		withMutation: function(fn) { return busy ? { error: "busy" } : fn(); },
		refresh: function() { st.refreshed++; },
	};
	st.rt = subStoreRuntime(function() { return cursor; }, function() { return ctx; });
	return st;
}

function auto(extra) {
	return { a: { ".type": "subscription", url: URL, ...extra }, s1: { ".type": "server" } };
}

test("enableSendHwid writes 1 only while the option is unset and the url is unchanged", function() {
	let st = fake(auto({}));
	assertEq(st.rt.enableSendHwid("a", URL), true);
	assertEq(st.sections.a.send_hwid, "1");
	assertEq(st.commits, 1);
	assertEq(st.refreshed, 1);
});

test("enableSendHwid never overrides a manual choice", function() {
	for (let mode in [ "0", "1", "" ]) {
		let st = fake(auto({ send_hwid: mode }));
		assertEq(st.rt.enableSendHwid("a", URL), false);
		assertEq(st.sections.a.send_hwid, mode);
		assertEq(st.commits, 0);
	}
});

test("enableSendHwid skips a subscription whose url changed meanwhile", function() {
	let st = fake(auto({}));
	assertEq(st.rt.enableSendHwid("a", "https://sub.example.net/other"), false);
	assertEq(st.sections.a.send_hwid, null);
	assertEq(st.commits, 0);
});

test("setSendHwid overrides any mode but only on subscription sections", function() {
	let st = fake(auto({ send_hwid: "1" }));
	assertEq(st.rt.setSendHwid("a", "0"), true);
	assertEq(st.sections.a.send_hwid, "0");
	assertEq(st.rt.setSendHwid("s1", "1"), false);
	assertEq(st.sections.s1.send_hwid, null);
	assertEq(st.rt.setSendHwid("missing", "1"), false);
	assertEq(st.commits, 1);
});

test("setSubOptions sets and deletes options in one commit, subscriptions only", function() {
	let st = fake(auto({ hwid_identity: "owner" }));
	assertEq(st.rt.setSubOptions("a", { hwid_identity: null, owner_ack: "1" }), true);
	assertEq(st.sections.a.hwid_identity, null);
	assertEq(st.sections.a.owner_ack, "1");
	assertEq(st.commits, 1);
	assertEq(st.rt.setSubOptions("s1", { owner_ack: "1" }), false);
	assertEq(st.sections.s1.owner_ack, null);
	assertEq(fake(auto({}), true).rt.setSubOptions("a", { owner_ack: "1" }), false);
});

test("busy mutation lock -> false, nothing written", function() {
	let st = fake(auto({}), true);
	assertEq(st.rt.enableSendHwid("a", URL), false);
	assertEq(st.rt.setSendHwid("a", "0"), false);
	assertEq(st.sections.a.send_hwid, null);
});

exit(run());
