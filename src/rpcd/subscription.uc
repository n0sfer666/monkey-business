// Подписка: разбор ответа панели и сохранение списка серверов с УЧЁТОМ ручного порядка.

import { fetchChecked, settle } from "./sub-fetch.uc";
import { selectBest } from "./select.uc";
import { LEGACY_SUB, isManual, serverSub, activeSubId } from "../lib/subs.uc";

// "upload=0; download=123; total=456; expire=789" -> объект (значения строками)
function parseUserinfo(s) {
	let out = { used_upload: "", used_download: "", total: "", expire: "" };
	if (type(s) != "string" || trim(s) == "")
		return out;
	for (let part in split(s, ";")) {
		let kv = split(trim(part), "=");
		if (length(kv) != 2)
			continue;
		let k = trim(kv[0]), v = trim(kv[1]);
		if (k == "upload") out.used_upload = v;
		else if (k == "download") out.used_download = v;
		else if (k == "total") out.total = v;
		else if (k == "expire") out.expire = v;
	}
	return out;
}

// Всё, чем задаётся ПОДКЛЮЧЕНИЕ, без имени: по этому же признаку форма узнаёт, что вставленная
// ссылка ведёт на уже заведённый сервер (переименованный дубль — всё равно дубль).
//
// Поля берутся ПО ПРОТОКОЛУ: у hysteria2 учётные данные лежат в password/obfs (без них два разных
// сервера на одном адресе схлопнулись бы в один), а vless-поля (uuid, security, transport, reality)
// к его подключению отношения не имеют — форма их у hysteria2-сервера и не хранит, так что общий
// набор ключей делал бы один и тот же сервер «разным» в зависимости от способа заведения.
function connectionKey(s) {
	let base = [ s.protocol || "vless", s.address || "", "" + (s.port || ""), s.sni || "" ];
	if ((s.protocol || "vless") == "hysteria2") {
		let ob = (type(s.obfs) == "object") ? s.obfs : {};
		push(base, s.password || "", ob.type || "", ob.password || "",
			(s.insecure == "1") ? "1" : "0", s.pin_sha256 || "", s.mport || "");
		return join("|", base);
	}
	let tr = (type(s.transport) == "object") ? s.transport : {};
	let re = (type(s.reality) == "object") ? s.reality : {};
	push(base, s.uuid || "", s.security || "", s.flow || "", s.fingerprint || "",
		(type(s.alpn) == "array") ? join(",", s.alpn) : "",
		re.publicKey || "", re.shortId || "", re.spiderX || "",
		tr.type || "", tr.path || "", tr.host || "", tr.mode || "", tr.serviceName || "");
	return join("|", base);
}

function serverKey(s) {
	return (s.tag || "") + "|" + connectionKey(s);
}

// СОХРАНИТЬ РУЧНОЙ ПОРЯДОК: выдать существующие серверы в их текущем порядке (матч по ключу,
// данные обновляются из свежей подписки), новые — в конец. Иначе re-fetch (Save&Apply/
// автообновление) сбрасывал бы drag-сортировку к порядку подписки.
//
// Ручные серверы переживают обновление на своей позиции: их нет в ответе панели, и без этого
// автообновление раз в сутки молча стирало бы всё, что добавлено ссылкой или руками. Совпавший по
// ключу сервер подписки при этом не добавляется вторым — данные у них одинаковы по определению
// ключа, а приоритет задаёт ручная позиция.
function mergeKeepingOrder(existing, fresh, id) {
	let byKey = {};
	for (let sv in fresh) {
		sv.sub = id;
		byKey[serverKey(sv)] = sv;
	}
	let ordered = [];
	let used = {};
	let manual = {};
	for (let old in existing) {
		let k = serverKey(old);
		if (isManual(old)) {
			push(ordered, old);
			used[k] = true;
			// Дубль ручного сервера ищем по подключению, а не по ключу с именем: сервер, добавленный
			// ссылкой и переименованный, иначе лёг бы в список вторым — уже из подписки.
			manual[connectionKey(old)] = true;
			continue;
		}
		if (serverSub(old) != id) {
			push(ordered, old);
			continue;
		}
		if (byKey[k] != null && used[k] == null) {
			if (old.disabled != null)
				byKey[k].disabled = old.disabled;
			push(ordered, byKey[k]);
			used[k] = true;
		}
	}
	for (let sv in fresh) {
		let k = serverKey(sv);
		if (used[k] == null && manual[connectionKey(sv)] == null) {
			push(ordered, sv);
			used[k] = true;
		}
	}
	return ordered;
}

const NAME_MAX = 64;
const OWNER_FIXABLE = { hwid_rejected: true, hwid_device_limit: true, hwid_unavailable: true };

function validUrl(url) {
	return match(url, /^https:\/\/[^ \t\r\n]+$/i) != null;
}

function subscriptionUpdate(ctx, args) {
	let id = (args != null && args.sub != null && args.sub != "") ? args.sub : LEGACY_SUB;
	let sub = ctx.getSubscription(id);
	if (sub == null)
		return { error: "unknown subscription" };
	let url = (args != null && args.url != null && args.url != "") ? args.url : sub.url;
	if (url == null || url == "")
		return { error: "no subscription url" };
	if (!validUrl(url))
		return { error: "invalid subscription url" };

	let got = fetchChecked(ctx, id, sub, url);
	if (got.error != null)
		return got;
	let resp = got.resp, res = got.parsed;
	if (length(res.servers) > 2000) return settle(ctx, id, sub, got, { error: "subscription_too_large", max: 2000 });
	if (length(res.servers) == 0)
		return settle(ctx, id, sub, got, { error: "no servers parsed", format: res.format, kept: length(ctx.getServers()) });

	let publish = function() {
		if (ctx.refresh != null) ctx.refresh();
		let current = ctx.getSubscription(id);
		if (current == null || current.url != sub.url) return { error: 'subscription_conflict' };
		let merged = mergeKeepingOrder(ctx.getServers(), res.servers, id);
		let info = resp.userinfo != null && resp.userinfo != '' ? parseUserinfo(resp.userinfo) : null;
		let enable = got.enable != null && current.send_hwid == null ? got.enable : null;
		if (ctx.storeSubscription != null) {
			if (!ctx.storeSubscription(id, url, merged, info, enable)) return { error: 'subscription_commit_failed' };
		} else {
			if (ctx.setServers(merged) === false) return { error: 'subscription_commit_failed' };
			ctx.setSubscriptionUrl(id, url);
			if (info != null) ctx.setUserinfo(id, info);
			if (enable != null) ctx.setSendHwid(id, enable);
		}
		// The applied snapshot remains authoritative after provider changes/removals.
		if (ctx.getSelectedServer() == null) selectBest(ctx);
		return { format: res.format, added: length(res.servers), errors: res.errors };
	};
	return settle(ctx, id, sub, got, ctx.withMutation != null ? ctx.withMutation(publish) : publish());
}

function newSubId(ctx) {
	for (let i = 0; i < 8; i++) {
		let id = "sub_" + ctx.randomHex();
		if (ctx.getSubscription(id) == null)
			return id;
	}
	return null;
}

function textArg(args, key) {
	return (args != null && type(args[key]) == "string") ? trim(args[key]) : "";
}

function cleanName(name) {
	return trim(substr(replace(name, /[[:cntrl:]]/g, ""), 0, NAME_MAX));
}

function emptyActive(ctx) {
	let id = activeSubId(ctx.getSubscriptions(), ctx.getGlobal().active_sub);
	let sub = (id != null) ? ctx.getSubscription(id) : null;
	if (sub == null || (sub.url != null && sub.url != ""))
		return null;
	for (let sv in ctx.getServers())
		if (serverSub(sv) == id)
			return null;
	return id;
}

function subscriptionAdd(ctx, args) {
	let url = textArg(args, "url");
	if (url == "")
		return { error: "no subscription url" };
	if (!validUrl(url))
		return { error: "invalid subscription url" };
	let id = newSubId(ctx);
	if (id == null)
		return { error: "no free subscription id" };
	let empty = emptyActive(ctx);
	if (ctx.addSubscription(id, cleanName(textArg(args, "name")) || "Subscription", url) === false) return { error: "subscription_commit_failed" };
	let res = subscriptionUpdate(ctx, { sub: id, url: url });
	let pending = res.error != null && args?.owner === true && OWNER_FIXABLE[res.error] === true;
	if (res.error != null && !pending) {
		ctx.removeSubscription(id, url);
		return { error: res.error };
	}
	res = pending ? { sub: id, owner_pending: res.error } : { ...res, sub: id };
	if (empty != null && ctx.setActiveSub(id)) {
		ctx.removeSubscription(empty, "");
		res.active_sub = id;
	}
	return res;
}

export { subscriptionUpdate, subscriptionAdd, parseUserinfo, serverKey, connectionKey, mergeKeepingOrder };
