import { lstat, open, readfile } from 'fs';
import { atomicPrivate, privateDirectory, privateJson } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { MAX_LINE, makeClassifier } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-log.uc';
import { incidentLimit } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-limit.uc';
import { incidentClock } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-clock.uc';
import { incidentBoundary } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-boundary.uc';
import { incidentStore } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-store.uc';
import { uptime } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-emit.uc';
import { ROOT, bootId, captureEngine, resolverRole, observeIface, healthFreshness } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/incident-observe.uc';

let mode = ARGV[0];
if (mode == 'iface' || mode == 'xray') {
	try {
		if (mode == 'iface') observeIface(ARGV[1], ARGV[2]);
		else captureEngine(ARGV[1]);
	} catch (_) {}
	exit(0);
}

const SEEN = ROOT + '/incident-replayed.json';
const BOOT_EVENT = ROOT + '/incident-boot-event.json';
const UNCLEAN = ROOT + '/incident-unclean-boot.json';
const RATE = ROOT + '/incident-rate.json';
const DIR = '/usr/local/monkey-business/diagnostics';
const TICK = '\x1e';
const boot = bootId();
if (boot == null || !privateDirectory(ROOT)) exit(1);
if (mode == 'prepare') {
	let previous = privateJson(SEEN, 128);
	if (previous == null && lstat(SEEN) != null) exit(1);
	exit(previous == boot ? 0 : 10);
}
if (mode != 'first' && mode != 'live') exit(1);
let input = open('/dev/stdin', 'r');
if (input == null || (mode == 'first' && !atomicPrivate(SEEN, sprintf('%J', boot)))) exit(1);

const sampleClock = incidentClock(boot);
const boundary = incidentBoundary(boot, ROOT);
let available = true, checkedDay = null, checkedEra = null;
function wallStamp(epoch) {
	let t = localtime(epoch);
	return t == null ? null :
		sprintf('%04d-%02d-%02dT%02d:%02d:%02d', t.year, t.mon, t.mday, t.hour, t.min, t.sec);
}
function utcEpoch(stamp) {
	let m = match(stamp, /^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})$/);
	if (m == null) return null;
	let date = { year: +m[1], mon: +m[2], mday: +m[3], hour: +m[4], min: +m[5], sec: +m[6] };
	let seconds = timegm(date);
	let roundTrip = seconds == null ? null : gmtime(seconds);
	for (let field in keys(date))
		if (roundTrip?.[field] != date[field]) return null;
	return seconds;
}
function calendar(awaitSync) {
	let sample = sampleClock(awaitSync);
	if (sample == null) return null;
	let stamp = wallStamp(sample.epoch);
	return stamp == null ? null : { day: substr(stamp, 0, 10), stamp, now: sample.epoch,
		since: sample.since, era: sample.era };
}
function permitted() {
	let observed = calendar();
	return observed != null && observed.day == checkedDay && observed.era == checkedEra;
}
let store = incidentStore(DIR, permitted), classify = makeClassifier(function(pid, url, stamp) {
	let epoch = utcEpoch(stamp);
	return epoch == null ? null : resolverRole(pid, url, wallStamp(epoch));
});
function warning(message) {
	system('logger -p daemon.warning -t mb-incident-log "' + message + '" 2>/dev/null');
}
function unavailable() {
	available = false;
	warning('private incident journal storage unavailable; recording stopped');
}
function prepareStorage(awaitSync) {
	let observed = available ? calendar(awaitSync) : null;
	if (observed == null) {
		checkedDay = null;
		return null;
	}
	if (checkedDay == observed.day && checkedEra == observed.era) return observed;
	let newEra = checkedDay == null || checkedEra != observed.era;
	checkedDay = observed.day;
	checkedEra = observed.era;
	let result;
	try { result = store.maintain(observed.day, newEra); } catch (_) { result = 'unavailable'; }
	if (result == 'ok') return observed;
	if (result == 'unavailable') unavailable();
	checkedDay = null;
	return null;
}
function inEra(event, observed) {
	if (type(event.time) != 'string') return false;
	if (event.source_time != null)
		return event.source_era == observed.era &&
			event.source_time >= observed.since && event.source_time <= observed.now;
	return event.source_era == null || event.source_era == observed.era;
}
function write(event, recent) {
	let observed = prepareStorage();
	if (observed == null || !inEra(event, observed))
		return;
	try {
		if (!atomicPrivate(RATE, sprintf('%J', { boot, recent }))) {
			unavailable();
			return;
		}
		let row = { ...event, boot_id: boot };
		delete row.source_time;
		delete row.source_era;
		let result = store.append(row, observed.day);
		if (result == 'unavailable') unavailable();
		else if (result == 'paused') checkedDay = null;
		else if (result == 'day_full')
			warning('incident journal daily limit reached for ' + substr(event.time, 0, 10));
	} catch (_) { unavailable(); }
}

let priorRate = privateJson(RATE, 2048);
let limitEra = null;
let limit = incidentLimit(write, function(now) {
	return { component: 'journal', event: 'rate_limit', severity: 'warning',
		time: calendar()?.stamp, uptime: now, source_era: limitEra };
}, priorRate?.boot == boot ? priorRate.recent : null);
function useEra(era) {
	if (limitEra == era) return;
	limit.resetGroups();
	limitEra = era;
}
let bootPending = privateJson(BOOT_EVENT, 128) != boot;
function recordBoot(now, observed) {
	if (!bootPending) return;
	bootPending = false;
	if (!atomicPrivate(BOOT_EVENT, sprintf('%J', boot))) {
		unavailable();
		return;
	}
	let bootTime = match(readfile('/proc/stat', 65536) || '', /\nbtime ([0-9]{1,12})\n/);
	let wall = bootTime == null ? null : wallStamp(+bootTime[1]);
	let event = { time: wall ?? observed.stamp, uptime: wall == null ? now : 0,
		component: 'boot', severity: 'info', event: wall == null ? 'observed' : 'started' };
	limit.add(event, now);
}

let unclean = privateJson(UNCLEAN, 128);
if (unclean?.boot != boot) unclean = null;
function uncleanBoot(now, observed) {
	if (unclean?.pending !== true) return;
	let saved = { boot, pending: false };
	if (!atomicPrivate(UNCLEAN, sprintf('%J', saved))) {
		unavailable();
		return;
	}
	unclean = saved;
	limit.add({ time: observed.stamp, component: 'boot', severity: 'warning', event: 'unclean_shutdown' }, now);
}
function readEvent(line, now) {
	let event = classify(line, now);
	if (event == null) return null;
	if (event.component == 'boot' && event.event == 'unclean_shutdown') {
		if (unclean == null) {
			let pending = { boot, pending: true };
			if (atomicPrivate(UNCLEAN, sprintf('%J', pending))) unclean = pending;
		}
		return null;
	}
	let when = utcEpoch(event.time);
	if (when == null) return null;
	event.time = wallStamp(when);
	event.source_time = when;
	return event;
}

let lastFreshness = null, invalidated = -1;
function tick(now) {
	let observed = prepareStorage(true);
	if (observed == null) return;
	useEra(observed.era);
	boundary.request(observed.era, now);
	recordBoot(now, observed);
	uncleanBoot(now, observed);
	let freshness = healthFreshness(boot, now, invalidated);
	if (lastFreshness != null && freshness != null && freshness != lastFreshness) {
		limit.add({ time: observed.stamp, uptime: now, component: 'observer', source: 'freshness', event: 'health',
			severity: freshness == 'stale' ? 'warning' : 'info', previous: lastFreshness, current: freshness,
			reason: freshness == 'stale' ? 'measurement_expired' : 'measurement_published' }, now);
	}
	lastFreshness = freshness;
	limit.tick(now);
}

let bytes = [], overlong = false, byte;
while ((byte = input.read(1)) != null && length(byte)) {
	if (byte != '\n') {
		if (!overlong && length(bytes) < MAX_LINE) push(bytes, byte);
		else overlong = true;
		continue;
	}
	if (!overlong && available) {
		let now = uptime();
		if (now != null) {
			let line = join('', bytes);
			if (line == TICK) tick(now);
			else if (!boundary.receive(line, calendar)) {
				let event = readEvent(line, now);
				let observed = event == null ? null : prepareStorage();
				if (observed != null && boundary.ready(observed.era)) event.source_era = observed.era;
				if (observed != null && inEra(event, observed)) {
					useEra(observed.era);
					recordBoot(now, observed);
					let sample = event.invalidated_measurement;
					if (sample == null || sample > invalidated) {
						if (sample != null) {
							invalidated = sample;
							delete event.invalidated_measurement;
							lastFreshness = 'stale';
						}
						limit.add(event, now);
					}
				}
			}
		}
	}
	bytes = [];
	overlong = false;
}
let now = uptime();
if (available && now != null) limit.tick(now);
input.close();
