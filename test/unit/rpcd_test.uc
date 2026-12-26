import { test, assert, assertEq, run } from "../harness.uc";
import * as h from "../../src/rpcd/handlers.uc";
import * as hstatus from "../../src/rpcd/status.uc";
import * as hsub from "../../src/rpcd/subscription.uc";
import * as hping from "../../src/rpcd/ping.uc";
import { directBypass } from "../../src/lib/bypass.uc";
import * as hsel from "../../src/rpcd/select.uc";
import { routingCheck, setRouting } from "../../src/rpcd/routing.uc";
import { readfile } from "fs";
import { findSelected, serverId } from "../../src/lib/subs.uc";
import { switchResponse } from "../../src/rpcd/switch-errors.uc";

const SUB = readfile("test/fixtures/sub_urilist.txt");
const SUB_HOPS = readfile("test/fixtures/sub_hop_dupes.txt");
const USERINFO = "upload=10; download=20; total=300; expire=1796738263";

function mockCtx(state) {
	return {
		getGlobal: function() { return state.global; },
		getDns: function() { return state.dns; },
		getAntiDpi: function() { return state.anti_dpi; },
		getSubscriptions: function() {
			state.subscription[".name"] = "subscription";
			return [ state.subscription ];
		},
		getSubscription: function(_id) { return state.subscription; },
		getServers: function() { return state.servers; },
		setServers: function(a) { state.servers = a; },
		getSelectedServer: function() { return findSelected(state.servers, state.selected); },
		setSelected: function(tag) { state.selected = tag; },
		setSubscriptionUrl: function(_id, u) { state.subscription.url = u; },
		setUserinfo: function(_id, o) {
			state.subscription.used_upload = o.used_upload;
			state.subscription.used_download = o.used_download;
			state.subscription.total = o.total;
			state.subscription.expire = o.expire;
		},
		fetchSubscription: function(_url) { return state.fetchResult; },
		pingServers: function(list) { return map(list, function(s) { return state.pings[s.tag]; }); },
		getPings: function() { return state.pingStore || {}; },
		setPings: function(p) { state.pingStore = p; },
		now: function() { return 0; },
		probeServer: function(s) { return (state.probeFail == null) || (state.probeFail[s.tag] !== true); },
		failoverCap: function() { return state.failoverCap || 0; },
		// enabledAtApply + applyIntent пинят ПОРЯДОК: туннель поднимается ДО commit'а тумблера, а
		// гейт по enabled в init-скрипте обходится явным intentOn (MB_INTENT=1) — только на пути
		// включения. Обратный порядок держал enabled=1 всю пробу серверов, и cron-watchdog успевал
		// поднять старый конфиг.
		applyConfig: function(j, intentOn) {
			state.applied = j;
			state.applyIntent = intentOn;
			state.enabledAtApply = state.global.enabled;
			return state.applyErr;
		},
		setCustomRouting: function(d, p) {
			state.custom = { direct: d, proxy: p };
			state.global.custom_direct = d;
			state.global.custom_proxy = p;
		},
		warn: function(m) { push(state.warns, m); },
		setMode: function(mode, region) {
			if (state.setModeFail)
				return false;
			state.global.routing_mode = mode;
			state.global.local_region = region;
			return true;
		},
		stopService: function() { state.stopped = true; },
		serviceRunning: function() { return state.running; },
		setEnabled: function(b) {
			if (state.setEnabledFail)
				return false;
			state.global.enabled = b ? "1" : "0";
			return true;
		},
		updateGeo: function() { return { status: "ok", files: ["geoip.dat", "geosite.dat"] }; },
		hysteriaInstalled: function() { return state.hysteriaInstalled === true; },
		applyHysteria: function(j) { state.hysteriaConf = j; return null; },
	};
}

function freshState() {
	return {
		global: { enabled: "0", routing_mode: "bypass-local", local_region: "ru", tproxy_port: 12345 },
		dns: { mode: "split", direct_dns: "223.5.5.5", doh_url: "https://1.1.1.1/dns-query" },
		anti_dpi: { default_fingerprint: "chrome", xhttp_padding: "0" },
		subscription: { url: "https://example/sub" },
		servers: [],
		selected: null,
		pings: {},
		running: false,
		fetchResult: null,
		applyErr: null,
		applied: null,
		stopped: false,
		warns: [],
	};
}

test("maskUuid masks middle", function() {
	assertEq(hstatus.maskUuid("11111111-2222-3333-4444-555555555555"), "1111..5555");
	assertEq(hstatus.maskUuid("short"), "****");
});

test("parseUserinfo extracts traffic fields", function() {
	let u = hsub.parseUserinfo(USERINFO);
	assertEq(u.used_upload, "10");
	assertEq(u.used_download, "20");
	assertEq(u.total, "300");
	assertEq(u.expire, "1796738263");
	let empty = hsub.parseUserinfo("");
	assertEq(empty.total, "");
});

test("status reflects state and exposes traffic", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.running = true;
	st.subscription.used_download = "20";
	st.subscription.total = "300";
	let r = hstatus.status(mockCtx(st));
	assertEq(r.enabled, true);
	assertEq(r.running, true);
	assertEq(r.routing_mode, "bypass-local");
	assertEq(r.local_region, "ru");
	assertEq(r.direct_bypass, true);
	assertEq(r.traffic.used_download, "20");
	assertEq(r.traffic.total, "300");
});

// Без фазы watchdog UI не мог отличить «поднимается» от «watchdog сдался и LAN идёт мимо VPN»
// и вечно показывал «Starting…».
test("status exposes watchdog phase and last event", function() {
	let st = freshState();
	let ctx = mockCtx(st);
	ctx.watchdogPhase = function() { return "down"; };
	ctx.lastEvent = function() { return "VPN stopped, LAN on direct."; };
	let r = hstatus.status(ctx);
	assertEq(r.wd_phase, "down");
	assertEq(r.last_event, "VPN stopped, LAN on direct.");
});

test("status stays valid when ctx has no watchdog hooks (older runtime)", function() {
	let r = hstatus.status(mockCtx(freshState()));
	assertEq(r.wd_phase, null);
	assertEq(r.last_event, "");
});

// В healthy плашки с событием в UI нет, а status опрашивается раз в 5с — lastEvent() дампит
// syslog, и звать его на каждом опросе значит жечь CPU роутера впустую.
test("status skips lastEvent while healthy", function() {
	let calls = 0;
	let ctx = mockCtx(freshState());
	ctx.watchdogPhase = function() { return "healthy"; };
	ctx.lastEvent = function() { calls++; return "should not be read"; };
	let r = hstatus.status(ctx);
	assertEq(r.wd_phase, "healthy");
	assertEq(r.last_event, "");
	assertEq(calls, 0);
});

test("subscriptionUpdate stores servers, url, userinfo and auto-selects", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: USERINFO };
	let ctx = mockCtx(st);
	let r = hsub.subscriptionUpdate(ctx, { url: "https://new/sub" });
	assertEq(r.format, "uri-list");
	assertEq(r.added, 2);
	assertEq(length(st.servers), 2);
	assertEq(st.subscription.url, "https://new/sub");
	assertEq(st.subscription.total, "300");
	assert(st.selected != null, "auto-selected a server");
});

// Автообновление раз в сутки не вправе переключать сервер: активный переживает fetch, если он в
// списке остался. Безусловный selectBest уводил бы человека с выбранного сервера на «лучший по
// пингу» — а с ним и точку выхода, страну и уже поднятый туннель.
test("subscriptionUpdate keeps the selected server", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.selected = st.servers[1].tag;
	st.pings = {};
	st.pings[st.servers[0].tag] = 1;
	st.pings[st.servers[1].tag] = 999;
	hsub.subscriptionUpdate(ctx, {});
	assertEq(st.selected, st.servers[1].tag);
});

// Обратная сторона: сервера с сохранённым тегом в новом списке нет — выбор обязан переехать сам,
// иначе туннель поднимался бы по первому попавшемуся.
test("subscriptionUpdate re-selects when the saved server is gone", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.selected = "vanished";
	hsub.subscriptionUpdate(ctx, {});
	assert(st.selected != "vanished", "выбор переехал на существующий сервер");
});

test("subscriptionUpdate preserves manual order on re-fetch", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	// эмулируем drag: реверс порядка
	st.servers = [ st.servers[1], st.servers[0] ];
	let firstTag = st.servers[0].tag;
	hsub.subscriptionUpdate(ctx, {});
	assertEq(st.servers[0].tag, firstTag);
	assertEq(length(st.servers), 2);
});

// Ручной сервер в ответе панели не приходит: без отдельной ветки автообновление раз в сутки
// молча стирало бы всё, что добавлено ссылкой или руками.
test("subscriptionUpdate keeps a manual server at its position", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let manual = {
		tag: "mine", protocol: "hysteria2", address: "1.2.3.4", port: 443, password: "pw",
		uuid: "", security: "tls", sni: "s", alpn: [], reality: null,
		transport: { type: "quic", path: "", host: "", mode: "", serviceName: "" },
		obfs: null, source: "manual",
	};
	st.servers = [ st.servers[0], manual, st.servers[1] ];
	hsub.subscriptionUpdate(ctx, {});
	assertEq(length(st.servers), 3);
	assertEq(st.servers[1].tag, "mine");
});

// Ссылку из формы человек обычно переименовывает. Ключ с именем такой сервер от подписочного не
// отличает, и тот же сервер лёг бы в список вторым — дубль ищем по подключению.
test("subscriptionUpdate does not re-add a renamed manual copy of a fetched server", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let copy = {};
	for (let k in st.servers[0])
		copy[k] = st.servers[0][k];
	copy.tag = "my-favourite";
	copy.source = "manual";
	st.servers = [ copy ];
	hsub.subscriptionUpdate(ctx, {});
	assertEq(length(st.servers), 2);
	assertEq(st.servers[0].tag, "my-favourite");
});

// Секция, заведённая в форме, может вообще не иметь source — «не subscription» и есть ручной.
test("subscriptionUpdate keeps a server with no source at all", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.servers = [ { tag: "hand", protocol: "vless", address: "9.9.9.9", port: 443, uuid: "u" } ];
	hsub.subscriptionUpdate(ctx, {});
	assertEq(st.servers[0].tag, "hand");
	assertEq(length(st.servers), 3);
});

test("subscriptionUpdate keeps distinct servers, collapses exact dupes (5-vs-7 fix)", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB_HOPS, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	// 5 ссылок: 🛡️NL/🛡️FR (один hop, отличие только tag), 🚀NL/🚀FR (разные порты), дубль 🛡️NL.
	// serverKey = идентичность подключения + tag -> 4 уникальных, точный дубль 🛡️NL схлопнут.
	assertEq(length(st.servers), 4);
	let hop = 0, tds = 0;
	for (let s in st.servers) {
		if (s.address == "hop.example.com") hop++;
		if (s.address == "tds.example.com") tds++;
	}
	// hop==2: два байт-идентичных 🛡️ (NL/FR) различены по tag, но точный дубль 🛡️NL схлопнут
	// (без tag в ключе было бы 1; без дедупа дубля — 3). tds==2: 🚀 различены по порту.
	assertEq(hop, 2);
	assertEq(tds, 2);
});

test("subscriptionUpdate falls back to saved url when arg empty", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let r = hsub.subscriptionUpdate(mockCtx(st), {});
	assertEq(r.added, 2);
});

test("subscriptionUpdate errors on empty url everywhere", function() {
	let st = freshState();
	st.subscription = {};
	let r = hsub.subscriptionUpdate(mockCtx(st), {});
	assertEq(r.error, "no subscription url");
});

test("subscriptionUpdate keeps old list on fetch failure", function() {
	let st = freshState();
	st.servers = [{ tag: "old", address: "x", port: 1, security: "tls", transport: { type: "tcp" }, uuid: "aaaaaaaa-bbbb" }];
	st.fetchResult = null;
	let r = hsub.subscriptionUpdate(mockCtx(st), {});
	assertEq(r.error, "fetch failed");
	assertEq(r.kept, 1);
	assertEq(length(st.servers), 1);
});

test("subscriptionUpdate reports empty parse without wiping", function() {
	let st = freshState();
	st.servers = [{ tag: "old", address: "x", port: 1, security: "tls", transport: { type: "tcp" }, uuid: "u" }];
	st.fetchResult = { status: 200, body: "not a subscription", userinfo: "" };
	let r = hsub.subscriptionUpdate(mockCtx(st), {});
	assertEq(r.error, "no servers parsed");
	assertEq(length(st.servers), 1);
});

test("serversList masks uuid and exposes priority sorted", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let r = hstatus.serversList(ctx);
	assertEq(length(r.servers), 2);
	assertEq(r.servers[0].uuid_masked, "****");
	assertEq(r.servers[0].priority, 0);
	assert(!exists(r.servers[0], "uuid"), "raw uuid not leaked");
});

const SUB_HY = "hy2://pass1@h.example:443#HY-A\nhy2://pass2@h.example:443#HY-A\n";

// Учётные данные hy2 лежат в password, а не в uuid: без него два разных сервера с одинаковыми
// адресом и тегом схлопнулись бы в один и половина подписки пропала бы на re-fetch.
test("subscriptionUpdate dedups hysteria servers by password, not address", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	let r = hsub.subscriptionUpdate(ctx, {});
	assertEq(r.added, 2);
	assertEq(length(st.servers), 2);
});

// Обфускация — часть подключения, а не косметика: с чужим obfs-password рукопожатие не проходит
// вовсе. Два таких сервера обязаны остаться двумя.
test("subscriptionUpdate keeps hysteria servers that differ only by obfs password", function() {
	let st = freshState();
	st.fetchResult = {
		status: 200,
		body: "hy2://pass1@h.example:443/?obfs=salamander&obfs-password=o1#HY\n" +
			"hy2://pass1@h.example:443/?obfs=salamander&obfs-password=o2#HY\n",
		userinfo: "",
	};
	let ctx = mockCtx(st);
	assertEq(hsub.subscriptionUpdate(ctx, {}).added, 2);
	assertEq(length(st.servers), 2);
});

test("protocol is exposed in status and servers list", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	assertEq(hstatus.serversList(ctx).servers[0].protocol, "hysteria2");
	assertEq(hstatus.status(ctx).protocol, "hysteria2");
});

test("configApply keep re-applies the current server without probing or reselecting", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.selected = serverId(st.servers[1]);
	st.probeFail = {};
	for (let s in st.servers) st.probeFail[s.tag] = true;
	let r = h.configApply(ctx, { keep: true });
	assertEq([r.ok, r.server, r.probed], [true, st.servers[1].tag, false]);
	assertEq(st.selected, serverId(st.servers[1]));
	st.selected = "vanished";
	assertEq(h.configApply(ctx, { keep: true }).error, "no_current_server");
});

test("configApply writes the hysteria config for a hy2 server", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.hysteriaInstalled = true;
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let r = h.configApply(ctx);
	assertEq(r.ok, true);
	assertEq(json(st.hysteriaConf).auth, "pass1");
	assertEq(json(st.applied).outbounds[0].protocol, "socks");
});

// Молча уйти в vless-путь нельзя: xray поднялся бы с аутбаундом в пустой socks при живом
// kill-switch, а снаружи это выглядит как «интернет пропал».
test("configApply refuses a hy2 server without the client installed", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let r = h.configApply(ctx);
	assert(r.error != null, "error returned");
	assert(st.applied == null, "xray config not applied");
});

test("serviceToggle refuses a hy2 server without the client installed", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let r = h.serviceToggle(ctx, { enabled: true });
	assert(r.error != null, "error returned");
	assertEq(r.enabled, false);
	assert(st.applied == null, "tunnel not started");
});

// Отказ уместен, только когда поднимать НЕЧЕГО. Живой vless ниже по списку — не тот случай:
// иначе hysteria на первой позиции без клиента запирала бы весь конфиг, а recovery.sh на отказе
// config_apply делает фазу down терминальной.
test("hy2 without the client is skipped in favour of a vless below it", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB_HY + SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let r = h.configApply(ctx);
	assertEq(r.ok, true);
	assertEq(r.server, "Server A");
	assertEq(json(st.applied).outbounds[0].protocol, "vless");
	assert(st.hysteriaConf == null, "hysteria config removed, not written");
});

// Пароль hy2 живёт в том же поле, что uuid у vless, — маскировать его «краями» значило бы отдавать
// 8 символов настоящего секрета в браузер на каждый рендер дашборда.
test("serversList never leaks parts of a hysteria password", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB_HY, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let s = hstatus.serversList(ctx).servers[0];
	assertEq(s.uuid_masked, "****");
	assert(!exists(s, "password"), "raw password not leaked");
});

test("selectBest picks first by order (priority), ignoring ping", function() {
	let st = freshState();
	st.servers = [
		{ tag: "A", address: "a", port: 1 },
		{ tag: "B", address: "b", port: 2 },
		{ tag: "C", address: "c", port: 3 },
	];
	st.pings = { "A": null, "B": 50, "C": 20 };
	let chosen = hsel.selectBest(mockCtx(st));
	assertEq(chosen.tag, "A");
	assertEq(st.selected, "A");
});

test("selectBest returns null when no servers", function() {
	let st = freshState();
	assert(hsel.selectBest(mockCtx(st)) == null, "null on empty");
});

test("configApply auto-selects and passes dns+anti_dpi", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	st.anti_dpi.xhttp_padding = "1";
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.selected = null;
	let r = h.configApply(ctx);
	assertEq(r.ok, true);
	assert(st.selected != null, "auto-selected");
	assert(index(st.applied, "dokodemo-door") >= 0, "has tproxy inbound");
	assert(index(st.applied, "dns") >= 0, "dns applied");
	// НЕ путь включения: обход гейта (intentOn) здесь запрещён, иначе config_apply снова поднимал бы
	// туннель при выключенном тумблере — ровно тот баг, из-за которого гейт и появился
	assert(!st.applyIntent, "config_apply does not bypass the enabled gate");
});

test("configApply re-selects first server by order (reorder switches active)", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	// эмулируем drag: второй сервер становится первым
	st.servers = [ st.servers[1], st.servers[0] ];
	st.selected = st.servers[1].tag;   // активен пока старый первый
	st.pings = {};                      // никто не пингуется -> fallback на первый по порядку
	h.configApply(ctx);
	assertEq(st.selected, serverId(st.servers[0]));
});

test("configApply errors with no servers", function() {
	let st = freshState();
	st.global.enabled = "1";
	let r = h.configApply(mockCtx(st));
	assert(index(r.error, "no servers") >= 0, "no-servers error");
});

test("configApply surfaces apply/validation error", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.applyErr = "xray: invalid config";
	let r = h.configApply(ctx);
	assertEq(r.error, "xray: invalid config");
});

test("configApply fails over past unreachable server to next working", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	// первый по приоритету не проходит пробу -> failover на второй (имя-агностично)
	st.probeFail = {};
	st.probeFail[st.servers[0].tag] = true;
	let r = h.configApply(ctx);
	assertEq(r.probed, true);
	assertEq(r.server, st.servers[1].tag);
	assertEq(st.selected, serverId(st.servers[1]));
	assert(index(st.applied, st.servers[1].address) >= 0, "applied uses second server");
});

test("configApply preserves the predecessor when no candidate is confirmed", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.probeFail = {};
	for (let s in st.servers)
		st.probeFail[s.tag] = true;
	let r = h.configApply(ctx);
	assertEq(r.error, "no_working_server");
	assertEq(st.applied, null);
});

// Сохранение настроек при выключенном VPN не должно ни поднимать туннель, ни трогать активный
// сервер, ни врать UI словом «applied»: enabled — источник истины для рантайма.
test("configApply skips runtime work while disabled", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let before = st.selected;
	st.global.enabled = "0";
	let r = h.configApply(ctx);
	assertEq(r.skipped, "disabled");
	assert(r.error == null, "not an error — настройки сохранены");
	assertEq(st.applied, null);
	assertEq(st.selected, before);
});

// Списки маршрутизации обязаны лечь в UCI даже при выключенном VPN — гейт стоит ПОСЛЕ записи,
// иначе правки молча терялись бы, а при включении применился бы старый сплит.
test("setRouting persists lists while disabled", function() {
	let st = freshState();
	let r = setRouting(mockCtx(st), { direct: "a.example", proxy: "b.example" });
	assertEq(r.skipped, "disabled");
	assertEq(st.custom.direct, "a.example");
	assertEq(st.custom.proxy, "b.example");
});

test("setRouting refuses invalid lines and writes nothing", function() {
	let st = freshState();
	st.global.enabled = "1";
	let r = setRouting(mockCtx(st), { direct: "a.example\nlocalhost", proxy: "b.example" });
	assertEq(r.error, "invalid_rules");
	assertEq(r.items, [ { list: "direct", line: 2, code: "not_full", arg: "localhost" } ]);
	assertEq(st.custom, null);
	assertEq(st.applied, null);
});

test("setRouting rolls the lists back when xray rejects the config", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.global.custom_direct = "old.example";
	st.global.custom_proxy = "";
	st.applyErr = "xray rejected the config: code not found in geosite.dat: NOSUCH";
	let r = setRouting(ctx, { direct: "a.example", proxy: "geosite:nosuch" });
	assertEq(r.error, st.applyErr);
	assertEq(st.custom, { direct: "old.example", proxy: "" });
});

test("setRouting rolls the lists back on any apply error", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.global.custom_direct = "old.example";
	st.global.custom_proxy = "old.proxy";
	st.applyErr = "geo databases missing — press \"Update geo databases\" on the Dashboard first";
	let r = setRouting(ctx, { direct: "a.example", proxy: "b.example" });
	assertEq(r.error, st.applyErr);
	assertEq(st.custom, { direct: "old.example", proxy: "old.proxy" });
});

test("routingCheck returns items and tolerates missing args", function() {
	assertEq(routingCheck({ direct: "ok.com", proxy: "geoip:" }).items,
		[ { list: "proxy", line: 1, code: "geo_empty", arg: "geoip" } ]);
	assertEq(routingCheck({}).items, []);
	assertEq(routingCheck(null).items, []);
});

test("configApply warns about stored invalid custom lines", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.global.custom_direct = "ok.com\nbad entry";
	st.global.custom_proxy = "localhost";
	st.warns = [];
	h.configApply(ctx);
	assertEq(uniq(st.warns), [ "rpcd: custom rules skipped: direct line 2 (space), proxy line 1 (not_full)" ]);
});

// Ядерный обход перестал быть отдельным тумблером: единственный источник истины — режим. Иначе
// оставалась пара, в которой xray гонит регион в туннель, а ядро в это же время уводит RU-CIDR
// мимо него — трафик идёт открытым в режиме, где пользователь этого не просил.
test("directBypass follows the routing mode and the region", function() {
	assertEq(directBypass({ routing_mode: "bypass-local", local_region: "ru" }), true);
	assertEq(directBypass({ routing_mode: "bypass-local", local_region: "cn" }), false);
	assertEq(directBypass({ routing_mode: "bypass-local", local_region: "other" }), false);
	assertEq(directBypass({ routing_mode: "gfwlist", local_region: "ru" }), false);
	assertEq(directBypass({ routing_mode: "global", local_region: "ru" }), false);
	// пустая секция = дефолты конфига (bypass-local + ru); пустая строка = то же самое, что
	// отсутствие ключа — иначе расчёт разъехался бы с mb_direct_bypass() в init-скрипте
	assertEq(directBypass({}), true);
	assertEq(directBypass({ routing_mode: "", local_region: "" }), true);
	assertEq(directBypass({ routing_mode: "", local_region: "cn" }), false);
});

test("setMode commits the pair, applies it and reports the derived bypass", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.applied = null;
	let r = h.setMode(ctx, { mode: "gfwlist", region: "cn" });
	assertEq(st.global.routing_mode, "gfwlist");
	assertEq(st.global.local_region, "cn");
	assertEq(r.direct_bypass, false);
	assert(st.applied != null, "config re-applied");
	assert(index(st.applied, "geosite:gfw") >= 0, "new mode is in the applied config");
});

// Мусор отсюда попадает в конфиг именем geo-категории (geoip:<region>) -> `xray -test` валится,
// и роутер перестаёт применять ЛЮБЫЕ настройки до ручной правки UCI.
test("setMode rejects unknown values without touching the config", function() {
	let st = freshState();
	let ctx = mockCtx(st);
	assert(index(h.setMode(ctx, { mode: "everything", region: "ru" }).error, "bad routing mode") >= 0, "mode validated");
	assert(index(h.setMode(ctx, { mode: "global", region: "geoip:ru" }).error, "bad local region") >= 0, "region validated");
	assertEq(st.global.routing_mode, "bypass-local");
	assertEq(st.global.local_region, "ru");
});

test("setMode keeps the current value for an omitted field", function() {
	let st = freshState();
	let r = h.setMode(mockCtx(st), { mode: "global" });
	assertEq(st.global.routing_mode, "global");
	assertEq(st.global.local_region, "ru");
	assertEq(r.skipped, "disabled");
});

// Провал apply оставлял бы файрвол по новой паре (init.d считает обход из UCI), а туннель — по
// старому конфигу: xray.json перегенерируется только успешным apply, и расхождение пережило бы
// ребут. Пара обязана откатиться.
test("setMode rolls the pair back when the apply fails", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.applyErr = "xray: invalid config";
	let r = h.setMode(ctx, { mode: "global", region: "cn" });
	assert(index(r.error, "invalid config") >= 0, "error is reported");
	assertEq(st.global.routing_mode, "bypass-local");
	assertEq(st.global.local_region, "ru");
});

// Незаписанная пара (read-only rootfs) — это «применили» при неизменившемся файрволе: init.d читает
// UCI, а не память курсора.
test("setMode reports a failed commit instead of applying", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.setModeFail = true;
	let ctx = mockCtx(st);
	let r = h.setMode(ctx, { mode: "global", region: "ru" });
	assert(index(r.error, "could not save") >= 0, "commit failure surfaces");
	assertEq(st.applied, null);
	assertEq(st.global.routing_mode, "bypass-local");
});

// Индикатор обхода — индикатор утечки: он показывает ФАКТ из nft, а не намерение из UCI (пара могла
// разойтись с применённым файрволом — правка uci руками, провал apply, выключенный VPN).
test("status prefers the applied bypass over the configured one", function() {
	let st = freshState();
	let ctx = mockCtx(st);
	ctx.directBypassActive = function() { return false; };
	assertEq(hstatus.status(ctx).direct_bypass, false);
	ctx.directBypassActive = function() { return true; };
	st.global.routing_mode = "global";
	assertEq(hstatus.status(ctx).direct_bypass, true);
});

// Дефолтный cap=0 обязан значить «весь список»: жёсткий потолок делал рабочий сервер в хвосте
// недостижимым ни для watchdog, ни для «Turn on».
test("selectWorking with default cap probes every server", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	let last = st.servers[length(st.servers) - 1];
	st.probeFail = {};
	for (let s in st.servers)
		st.probeFail[s.tag] = (s.tag != last.tag);
	let r = hsel.selectWorking(ctx);
	assertEq(r.probed, true);
	assertEq(r.server.tag, last.tag);
});

test("selectWorking honours an explicit cap", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.failoverCap = 1;
	st.probeFail = {};
	st.probeFail[st.servers[0].tag] = true;
	let r = hsel.selectWorking(ctx);
	assertEq(r.error, "no_working_server");
});

test("serviceToggle on connects (selects+applies+enables)", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.selected = null;
	st.global.enabled = "0";
	let r = h.serviceToggle(ctx, { enabled: true });
	assertEq(r.enabled, true);
	assertEq(st.global.enabled, "1");
	assert(st.applied != null, "config applied on connect");
	// тумблер коммитится ПОСЛЕ применения, а гейт обходится intentOn — иначе enabled=1 висел бы всё
	// время пробы серверов и watchdog поднял бы старый конфиг в это окно
	assertEq(st.enabledAtApply, "0");
	assertEq(st.applyIntent, true);
});

test("serviceToggle on without servers errors, stays off", function() {
	let st = freshState();
	let r = h.serviceToggle(mockCtx(st), { enabled: true });
	assertEq(r.enabled, false);
	assert(index(r.error, "no servers") >= 0, "error reported");
});

test("serviceToggle on surfaces apply error, stays off", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.applyErr = "bad config";
	let r = h.serviceToggle(ctx, { enabled: true });
	assertEq(r.enabled, false);
	assertEq(r.error, "bad config");
	// тумблер не включился: применение провалилось, а enabled=1 без туннеля заставил бы watchdog
	// «лечить» сервис, которого нет, и дашборд показывал бы «on»
	assertEq(st.global.enabled, "0");
});

// Намерение не легло в UCI (read-only rootfs): туннель уже поднят обходом гейта, оставлять его
// нельзя — за таким xray+kill-switch никто не следит, а дашборд показывает «off».
test("serviceToggle on tears down the tunnel if intent cannot be saved", function() {
	let st = freshState();
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	let ctx = mockCtx(st);
	hsub.subscriptionUpdate(ctx, {});
	st.setEnabledFail = true;
	let r = h.serviceToggle(ctx, { enabled: true });
	assertEq(r.enabled, false);
	assert(index(r.error, "could not save") >= 0, "honest error");
	assertEq(st.stopped, true);
	assertEq(st.global.enabled, "0");
});

test("serviceToggle off stops and disables", function() {
	let st = freshState();
	st.global.enabled = "1";
	let r = h.serviceToggle(mockCtx(st), { enabled: false });
	assertEq(r.enabled, false);
	assertEq(st.global.enabled, "0");
	assertEq(st.stopped, true);
});

test("legacy ping explicitly requests API migration", function() {
	assertEq(hping.serversPing({}).error, "deprecated");
});

test("geoUpdate returns status", function() {
	assertEq(h.geoUpdate(mockCtx(freshState())).status, "ok");
});

function subscriptionSwitchCtx(st) {
	let ctx = mockCtx(st);
	ctx.getSubscriptions = function() { return [ { ".name": "primary" }, { ".name": "reserve" } ]; };
	ctx.setActiveSub = function(id) {
		if (id == "primary" && st.restoreFails) return false;
		st.global.active_sub = id;
		return true;
	};
	ctx.clearAutoswitch = function() {};
	return ctx;
}

test("manual subscription switch reports the subscription of the effective server", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.global.active_sub = "primary";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	hsub.subscriptionUpdate(mockCtx(st), {});
	st.servers[0].sub = "primary";
	st.servers[1].sub = "reserve";
	st.probeFail = { [st.servers[1].tag]: true };
	let res = h.subscriptionSelect(subscriptionSwitchCtx(st), { sub: "reserve" });
	assertEq([ res.ok, res.active_sub, res.server_sub ], [ true, "reserve", "primary" ]);
	assertEq(res.server_id, serverId(st.servers[0]));
});

test("failed subscription restore exposes rollback_failed without changing the old RPC error", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.global.active_sub = "primary";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	hsub.subscriptionUpdate(mockCtx(st), {});
	st.servers[0].sub = "primary";
	st.servers[1].sub = "reserve";
	st.applyErr = "runtime_reload_failed";
	st.restoreFails = true;
	let res = switchResponse(h.subscriptionSelect(subscriptionSwitchCtx(st), { sub: "reserve" }));
	assertEq([ res.error, res.error_code, st.global.active_sub ],
		[ "runtime_reload_failed", "rollback_failed", "reserve" ]);
});

test("a thrown subscription apply restores the raw active subscription", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.global.active_sub = "primary";
	let ctx = subscriptionSwitchCtx(st);
	ctx.runtimeFence = function() { die("private write failure"); };
	let res = switchResponse(h.subscriptionSelect(ctx, { sub: "reserve" }));
	assertEq([ res.error, res.error_code, st.global.active_sub ],
		[ "internal_error", "internal_error", "primary" ]);
});

test("subscription rollback checks persisted state and does not overwrite a different choice", function() {
	for (let row in [
		[ "throw", "rollback_failed", "reserve", 1 ],
		[ "not_saved", "rollback_failed", "reserve", 1 ],
		[ "unreadable", "rollback_failed", "reserve", 0 ],
		[ "concurrent", "rollback_failed", "newer", 0 ],
		[ "saved_then_throw", "internal_error", "primary", 1 ],
	]) {
		let outcome = row[0];
		let st = freshState();
		st.global.enabled = "1";
		st.global.active_sub = "primary";
		let ctx = subscriptionSwitchCtx(st);
		ctx.getPersistedActiveSub = function() {
			return outcome == "unreadable" ? null : st.global.active_sub;
		};
		let setActiveSub = ctx.setActiveSub;
		let restoreAttempts = 0;
		ctx.setActiveSub = function(id) {
			if (id != "primary") return setActiveSub(id);
			restoreAttempts++;
			if (outcome == "saved_then_throw") {
				setActiveSub(id);
				die("error after restore committed");
			}
			if (outcome == "throw") die("restore failed");
			return true;
		};
		ctx.runtimeFence = function() {
			if (outcome == "concurrent") st.global.active_sub = "newer";
			die("private write failure");
		};
		let res = switchResponse(h.subscriptionSelect(ctx, { sub: "reserve" }));
		assertEq([ res.error, res.error_code, st.global.active_sub ],
			[ "internal_error", row[1], row[2] ]);
		assertEq(restoreAttempts, row[3]);
	}
});

test("post-apply housekeeping cannot turn a committed subscription switch into a rejection", function() {
	let st = freshState();
	st.global.enabled = "1";
	st.global.active_sub = "primary";
	st.fetchResult = { status: 200, body: SUB, userinfo: "" };
	hsub.subscriptionUpdate(mockCtx(st), {});
	st.servers[0].sub = "primary";
	st.servers[1].sub = "reserve";
	let ctx = subscriptionSwitchCtx(st);
	ctx.setSelected = function() { die("legacy selection unavailable"); };
	ctx.recoveryFence = function() { die("recovery fence unavailable"); };
	ctx.clearAutoswitch = function() { die("autoswitch marker unavailable"); };
	let res = switchResponse(h.subscriptionSelect(ctx, { sub: "reserve" }));
	assertEq([ res.ok, res.active_sub, res.server_sub, res.error, st.global.active_sub ],
		[ true, "reserve", "reserve", null, "reserve" ]);
	assert(st.applied != null, "working configuration was committed");
	res = switchResponse(h.subscriptionSelect(ctx, { sub: "reserve" }));
	assertEq([ res.ok, res.unchanged, res.error ], [ true, true, null ]);
});

test("manual errors preserve legacy contract without exposing unknown backend text as a code", function() {
	let res = switchResponse({ error: "unknown subscription" });
	assertEq([ res.error, res.error_code ], [ "unknown subscription", "unknown_subscription" ]);
	assertEq(switchResponse({ error: "https://private.invalid/token" }).error_code, "internal_error");
});

exit(run());
