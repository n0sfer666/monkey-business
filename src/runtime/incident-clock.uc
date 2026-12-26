import { popen, unlink } from 'fs';
import { atomicPrivate, privateJson } from './private-store.uc';

const NS = 1000000000, MAX_NS = 9000000000000000000;
const MAX_SAMPLE_NS = 10000000, ROUNDING_NS = 1000;
// BusyBox MAXPOLL=12. Look actively for a positive sample after one maximum
// poll; the approved limit allows two without a positive kernel observation.
const MAX_POLL_NS = 4096 * NS, HOLDOVER_NS = 2 * MAX_POLL_NS;
const CHECKPOINT_NS = 60 * NS;

function kernelSample(awaitSync) {
	let proc = popen('exec /usr/share/monkey-business/mb-incident-clock' +
		(awaitSync ? ' --await' : '') + ' 2>/dev/null', 'r');
	if (proc == null) return null;
	let text = proc.read(80), status = proc.close();
	let match_ = status == 0 && text != null
		? match(text, /^([0-9]{1,19}) ([0-9]{1,19}) ([0-9]{1,19}) ([12])\n$/) : null;
	return match_ == null ? null : { before: int(match_[1]), wall: int(match_[2]), after: int(match_[3]),
		quality: int(match_[4]) };
}

function valid(sample) {
	return type(sample?.before) == 'int' && type(sample.wall) == 'int' && type(sample.after) == 'int' &&
		sample.before >= 0 && sample.wall > 0 && sample.wall <= MAX_NS &&
		sample.after >= sample.before && sample.after <= MAX_NS &&
		sample.after - sample.before <= MAX_SAMPLE_NS && (sample.quality == 1 || sample.quality == 2);
}

function continuous(anchor, sample) {
	// Both kernel clocks are slewed together. The brackets bound scheduling and
	// adjtimex's microsecond precision without masking a wall-clock step.
	return sample.before >= anchor.after &&
		sample.wall - sample.after <= anchor.wall - anchor.before + ROUNDING_NS &&
		anchor.wall - anchor.after <= sample.wall - sample.before + ROUNDING_NS;
}

function incidentClock(boot, root, readSample) {
	root = root ?? '/tmp/mb-runtime';
	readSample = readSample ?? kernelSample;
	const path = root + '/incident-clock.json';
	let anchor = privateJson(path, 256);
	if (anchor?.boot != boot || !valid(anchor) || anchor.quality != 2 ||
		type(anchor.confirmed) != 'int' || anchor.confirmed < anchor.after || anchor.confirmed > MAX_NS)
		anchor = null;
	let lastPositive = anchor?.confirmed;
	return function(awaitSync) {
		let sample = readSample(awaitSync && anchor == null);
		if (awaitSync && anchor != null && sample?.quality == 1 && sample.after - lastPositive >= MAX_POLL_NS)
			sample = readSample(true);
		let sameEra = valid(sample) && anchor != null && continuous(anchor, sample) &&
			sample.after >= lastPositive && sample.after - lastPositive < HOLDOVER_NS;
		// The older BusyBox maxerror ceiling can extend a continuous era
		// between NTP polls; it cannot establish or re-establish one.
		if (!valid(sample) || (sample.quality != 2 && !sameEra)) {
			if (anchor != null) unlink(path);
			anchor = null;
			lastPositive = null;
			return null;
		}
		if (!sameEra) {
			// This is a new synchronized era, not reuse of an NTP callback.
			let next = { boot, ...sample, confirmed: sample.after };
			if (!atomicPrivate(path, sprintf('%J', next))) return null;
			anchor = next;
			lastPositive = sample.after;
		} else if (sample.quality == 2) {
			lastPositive = sample.after;
			// A restart may conservatively expire sooner, never later.
			if (lastPositive - anchor.confirmed >= CHECKPOINT_NS) {
				let next = { ...anchor, confirmed: lastPositive };
				if (atomicPrivate(path, sprintf('%J', next))) anchor = next;
			}
		}
		return { epoch: int(sample.wall / NS), since: int(anchor.wall / NS), era: anchor.before };
	};
}

export { incidentClock };
