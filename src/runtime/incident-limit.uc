const WINDOW = 60, LIMIT = 30, MAX_GROUPS = 128;

function incidentLimit(write, overflowEvent, previous) {
	let groups = {}, recent = (type(previous) == 'array' && length(previous) <= LIMIT) ? previous : [];
	let dropped = 0, overflowAt = null;

	function record(event, now) {
		if (length(recent) == LIMIT) {
			dropped += event.count ?? 1;
			return;
		}
		push(recent, now);
		write(event, recent);
	}

	function tick(now) {
		while (length(recent) && recent[0] <= now - WINDOW) shift(recent);
		if (dropped && length(recent) < LIMIT && (overflowAt == null || now - overflowAt >= WINDOW)) {
			let event = overflowEvent(now);
			event.count = dropped;
			dropped = 0;
			overflowAt = now;
			record(event, now);
		}
		for (let key in keys(groups)) {
			let group = groups[key];
			if (group.until > now) continue;
			delete groups[key];
			if (group.count) record({ ...group.last, summary: true, count: group.count }, now);
		}
	}

	function add(event, now) {
		tick(now);
		let transition = event.current != null;
		let key = sprintf('%J', transition ? [event.component, event.source, event.event] :
			[event.component, event.event, event.reason, event.method, event.code, event.step,
				event.facility, event.severity, event.syslog_severity, event.role, event.instance]);
		let group = groups[key];
		if (group == null) {
			if (length(keys(groups)) == MAX_GROUPS) { dropped++; return; }
			group = groups[key] = { until: now + WINDOW, admitted: 0, count: 0 };
		}
		if (group.admitted < (transition ? 2 : 1)) {
			group.admitted++;
			record(event, now);
		} else {
			group.count++;
			group.last = event;
		}
	}

	function resetGroups() {
		groups = {};
		dropped = 0;
		overflowAt = null;
	}

	return { add, tick, resetGroups };
}

export { incidentLimit };