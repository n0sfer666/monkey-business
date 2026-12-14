import { unlink } from 'fs';
import { privateDirectory, atomicPrivate, nonce } from './private-store.uc';

function sha256Hex(sh, text) {
	if (!privateDirectory('/tmp/mb-runtime')) return null;
	let file = '/tmp/mb-runtime/sha-' + nonce();
	if (!atomicPrivate(file, text)) return null;
	let out = sh.runCapture('sha256sum < ' + file + ' 2>/dev/null');
	unlink(file);
	let m = out.ok ? match(out.out, /^([0-9a-f]{64})[ \t]/) : null;
	return m != null ? m[1] : null;
}

export { sha256Hex };
