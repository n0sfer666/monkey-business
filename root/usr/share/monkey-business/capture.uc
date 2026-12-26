{%
import { NOT_FOUND, FAILED, captureToken, settleCapture, cgiResponse }
	from '/usr/share/rpcd/ucode/lib/monkey-business/capture/request.uc';
import { captureStore } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/capture-store.uc';

global.handle_request = function(env) {
	let res = NOT_FOUND;
	try {
		let store = captureStore(), now = time();
		store.sweep(now);
		res = settleCapture(store, captureToken(env.PATH_INFO),
			{ method: env.REQUEST_METHOD, remote: env.REMOTE_ADDR, headers: env.headers }, now);
	} catch (e) {
		res = FAILED;
	}
	uhttpd.send(cgiResponse(res));
};
