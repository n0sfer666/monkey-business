import { CONFIG } from './paths.uc';

function writeSendHwid(self, freshCursor, id, value, expect) {
	let ctx = self(), result = ctx.withMutation(function() {
		let cursor = freshCursor();
		if (cursor.get(CONFIG, id) != 'subscription') return { ok: false };
		if (expect != null && (cursor.get(CONFIG, id, 'send_hwid') != null || cursor.get(CONFIG, id, 'url') != expect.url))
			return { ok: false };
		cursor.set(CONFIG, id, 'send_hwid', value);
		return { ok: cursor.commit(CONFIG) === true };
	});
	ctx.refresh();
	return result.ok === true;
}

function writeOptions(self, freshCursor, id, options) {
	let ctx = self(), result = ctx.withMutation(function() {
		let cursor = freshCursor();
		if (cursor.get(CONFIG, id) != 'subscription') return { ok: false };
		for (let name in options) {
			if (options[name] == null) cursor.delete(CONFIG, id, name);
			else cursor.set(CONFIG, id, name, options[name]);
		}
		return { ok: cursor.commit(CONFIG) === true };
	});
	ctx.refresh();
	return result.ok === true;
}

function subStoreRuntime(freshCursor, self) {
	return {
		setSubOptions: function(id, options) { return writeOptions(self, freshCursor, id, options); },
		setSendHwid: function(id, value) { return writeSendHwid(self, freshCursor, id, value, null); },
		enableSendHwid: function(id, url) { return writeSendHwid(self, freshCursor, id, '1', { url: url }); },
	};
}

export { subStoreRuntime };
