{%
import { NOT_FOUND, FAILED, captureToken, handleCapture, cgiResponse }
	from '/usr/share/rpcd/ucode/lib/monkey-business/capture/request.uc';
import { captureStore } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/capture-store.uc';

global.handle_request = function(env) {
	let res = NOT_FOUND;
	try {
		let store = captureStore(), now = time(), token = captureToken(env.PATH_INFO);
		store.sweep(now);
		let out = handleCapture({ method: env.REQUEST_METHOD, remote: env.REMOTE_ADDR, headers: env.headers },
			token != null ? store.read(token) : null, now);
		res = out.record == null || store.write(token, out.record) ? out.response : FAILED;
	} catch (e) {
		res = FAILED;
	}
	uhttpd.send(cgiResponse(res));
};
