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

export { connectionKey };
