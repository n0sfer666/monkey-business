import { connectionKey } from "../lib/connection-key.uc";

const NETWORKS = { splithttp: "xhttp", raw: "tcp" };
const CLIENT_MASKS = { fragment: true };

function str(v) {
	return (type(v) == "string") ? v : "";
}

function obj(v) {
	return (type(v) == "object") ? v : {};
}

function first(v) {
	return (type(v) == "array") ? obj(v[0]) : {};
}

function bad(reason) {
	return { error: reason };
}

function streamQuery(st) {
	let raw = str(st.network) || "tcp";
	let net = NETWORKS[raw] || raw;
	let t = obj(st[raw + "Settings"]);
	let sec = str(st.security) || "none";
	let s = obj(st[sec + "Settings"]);
	let alpn = (type(s.alpn) == "array") ? filter(s.alpn, (a) => type(a) == "string") : [];
	return {
		type: net,
		path: str(t.path),
		host: str(t.host) || str(obj(t.headers).Host),
		mode: str(t.mode),
		serviceName: str(t.serviceName),
		security: sec,
		sni: str(s.serverName),
		fp: str(s.fingerprint),
		alpn: join(",", alpn),
		pbk: str(s.publicKey),
		sid: str(s.shortId),
		spx: str(s.spiderX),
	};
}

function tcpMasksError(st) {
	let raw = str(st.network) || "tcp";
	let header = ((NETWORKS[raw] || raw) == "tcp") ? str(obj(obj(st[raw + "Settings"]).header).type) : "";
	if (header != "" && header != "none")
		return "unsupported tcp header '" + header + "'";
	for (let m in (type(obj(st.finalmask).tcp) == "array") ? st.finalmask.tcp : [])
		if (!CLIENT_MASKS[str(obj(m).type)])
			return "unsupported tcp mask '" + str(obj(m).type) + "'";
	return null;
}

function vlessUri(o, st) {
	let v = (type(o.settings?.vnext) == "array") ? first(o.settings.vnext) : obj(o.settings);
	let user = (type(v.users) == "array") ? first(v.users) : v;
	let masks = tcpMasksError(st);
	if (masks != null)
		return bad(masks);
	let q = streamQuery(st);
	q.flow = str(user.flow);
	q.encryption = str(user.encryption);
	return { scheme: "vless", user: str(user.id), host: str(v.address), port: v.port, query: q };
}

function hysteriaUri(o, st) {
	let s = obj(o.settings);
	let hs = obj(st.hysteriaSettings);
	let tls = obj(st.tlsSettings);
	if ((s.version ?? hs.version ?? 2) != 2)
		return bad("unsupported hysteria version");
	if (type(tls.pinnedPeerCertificateChainSha256) == "array" && length(tls.pinnedPeerCertificateChainSha256) > 0)
		return bad("unsupported pinned certificate");
	let q = { sni: str(tls.serverName), insecure: (tls.allowInsecure === true) ? "1" : "" };
	for (let m in (type(obj(st.finalmask).udp) == "array") ? st.finalmask.udp : []) {
		if (str(obj(m).type) != "salamander")
			return bad("unsupported udp mask '" + str(obj(m).type) + "'");
		q.obfs = "salamander";
		q["obfs-password"] = str(obj(m.settings).password);
	}
	let hop = obj(hs.udphop).port;
	q.mport = (type(hop) == "int") ? "" + hop : str(hop);
	let auth = replace(str(hs.auth), "%", "%25");
	return { scheme: "hysteria2", user: auth, host: str(s.address), port: s.port, query: q };
}

const BUILDERS = { vless: vlessUri, hysteria: hysteriaUri };

function outboundUri(o, name) {
	let u = BUILDERS[o.protocol](o, obj(o.streamSettings));
	if (u.error == null && (u.host == "" || type(u.port) != "int"))
		u = bad("invalid address or port");
	if (u.error != null)
		return bad(u.error + ": " + (name || str(o.tag) || o.protocol));
	u.tag = str(o.tag);
	return u;
}

function proxies(cfg) {
	let outs = (type(obj(cfg).outbounds) == "array") ? cfg.outbounds : [];
	return filter(outs, (o) => type(o) == "object" && BUILDERS[o.protocol] != null);
}

function parseXrayJson(raw, normalize) {
	let doc = null;
	try {
		doc = json(raw);
	} catch (e) {
		return { servers: [], errors: [ "unrecognized json subscription" ] };
	}
	let configs = (type(doc) == "array") ? doc : [ doc ];
	let servers = [], errors = [], seen = {};
	for (let pass in [ 1, 2 ])
		for (let cfg in configs) {
			let outs = proxies(cfg);
			if ((pass == 1) != (length(outs) == 1))
				continue;
			let name = str(obj(cfg).remarks);
			for (let o in outs) {
				let u = outboundUri(o, name);
				let r = (u.error != null) ? u : normalize({ ...u, fragment: (pass == 1) ? name : trim(name + " " + u.tag) },
					u.scheme + "://" + u.host);
				let key = (r.error == null) ? connectionKey(r.server) : null;
				if (r.error != null) {
					if (index(errors, r.error) < 0)
						push(errors, r.error);
				} else if (!seen[key]) {
					seen[key] = true;
					push(servers, r.server);
				}
			}
		}
	return { servers: servers, errors: errors };
}

export { parseXrayJson };
