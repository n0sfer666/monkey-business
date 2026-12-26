import { atomicPrivate, nonce, privateJson } from './private-store.uc';

const MARKER = 'mb-incident-log: clock_boundary ';

// A marker sent through logd separates old queued/replayed input from live
// events in this clock era. Wall timestamps alone cannot establish that order.
function incidentBoundary(boot, root) {
	const path = root + '/incident-input-boundary.json';
	let saved = privateJson(path, 128);
	let readyEra = saved?.boot == boot ? saved.era : null;
	let pendingEra = null, token = null, sent = null;
	function request(era, now) {
		if (readyEra == era) return;
		if (pendingEra != era) {
			pendingEra = era;
			token = nonce();
			sent = null;
		}
		// The reader may not have attached to logd when the first marker is sent.
		if (sent == null || now - sent >= 3) {
			sent = now;
			system('logger -p daemon.info -t mb-incident-log "clock_boundary ' + token + '" 2>/dev/null');
		}
	}
	function receive(line, calendar) {
		if (index(line, MARKER) < 0) return false;
		let found = match(line, / daemon\.info mb-incident-log: clock_boundary ([0-9a-f]{32})$/);
		if (found != null && token != null && found[1] == token && calendar()?.era == pendingEra &&
			atomicPrivate(path, sprintf('%J', { boot, era: pendingEra }))) {
			readyEra = pendingEra;
			token = null;
		}
		return true;
	}
	return { request, receive, ready: function(era) { return readyEra == era; } };
}

export { incidentBoundary };
