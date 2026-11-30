import { lstat, lsdir, mkdir, open, readfile, rename, unlink } from 'fs';

const MAX_DAY = 512 * 1024, MAX_TOTAL = 16 * 1024 * 1024, MAX_RECORD = 1024;
const MAX_STATE = 4096;
// Leave room for both versions during an atomic update, including after a crash.
const JOURNAL_BUDGET = MAX_TOTAL - 2 * MAX_STATE;
const LEGACY = ['events.jsonl', 'events.jsonl.1'];
const PRODUCTION = '/usr/local/monkey-business/diagnostics';
const MONTH_DAYS = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

// A Gregorian day number is independent of local offset and the length of a local day.
function dayNumber(date) {
	let m = type(date) == 'string' && length(date) == 10
		? match(date, /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/) : null;
	if (m == null) return null;
	let year = int(m[1], 10), month = int(m[2], 10), day = int(m[3], 10);
	if (year < 1 || month < 1 || month > 12 || day < 1) return null;
	let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
	if (day > MONTH_DAYS[month - 1] + (month == 2 && leap ? 1 : 0)) return null;
	let prev = year - 1;
	let number = prev * 365 + int(prev / 4) - int(prev / 100) + int(prev / 400) + day;
	for (let i = 0; i < month - 1; i++) number += MONTH_DAYS[i];
	return number + (month > 2 && leap ? 1 : 0);
}

function eventDate(event) {
	let stamp = event?.time;
	if (type(stamp) != 'string' || length(stamp) != 19 ||
		!match(stamp, /^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$/))
		return null;
	return substr(stamp, 0, 10);
}

// Walk the ancestors before creating or opening anything. The only writable
// ancestor allowed is root's sticky /tmp; non-root cannot replace its root-owned children.
function privateDirectory(path, create) {
	if (type(path) != 'string' || !match(path, /^\/[^\/]+(\/[^\/]+)*$/))
		return null;
	let here = '', st;
	for (let part in split(substr(path, 1), '/')) {
		if (part == '.' || part == '..') return null;
		here += '/' + part;
		let leaf = here == path;
		st = lstat(here);
		if (st == null && create) {
			if (leaf) mkdir(here, 0o700);
			else if (path == PRODUCTION && (here == '/usr/local' || here == '/usr/local/monkey-business'))
				mkdir(here, 0o755);
			st = lstat(here);
		}
		if (st?.type != 'directory' || st.uid != 0) return null;
		if (leaf ? (st.mode & 0o7777) != 0o700 :
			(st.mode & 0o022) != 0 && !(here == '/tmp' && (st.mode & 0o1000) != 0))
			return null;
	}
	return st;
}

function safeFile(st) {
	return st?.type == 'file' && st.uid == 0 && (st.mode & 0o7777) == 0o600 && st.nlink == 1;
}

function sameDirectory(a, b) {
	return a != null && b != null && a.inode == b.inode &&
		a.dev.major == b.dev.major && a.dev.minor == b.dev.minor;
}

// Only a single bounded write can be incomplete. Never scan past that tail.
function tailOffset(fd, end) {
	if (end == 0) return 0;
	if (!fd.seek(end - 1)) return null;
	if (fd.read(1) == '\n') return end;
	let start = max(0, end - MAX_RECORD);
	if (!fd.seek(start)) return null;
	let tail = fd.read(end - start);
	if (length(tail) != end - start) return null;
	let last = rindex(tail, '\n');
	return last >= 0 ? start + last + 1 : (start == 0 ? 0 : null);
}

// fseek flushes pending output and reports its error on both supported
// ucode versions; their fs.file.flush() return values differ.
function writeComplete(fd, row, end) {
	return fd.write(row) == length(row) && fd.seek(0, 2) && fd.tell() == end;
}

function incidentStore(dir, permitted) {
	permitted = permitted ?? function() { return true; };
	const statePath = dir + '/.closed-days.json', pendingPath = dir + '/.closed-days.new';
	let total = 0, checkedDay = null, closed = null;

	function loadClosed() {
		if (closed != null) return true;
		let st = lstat(statePath), dates = [];
		if (st != null) {
			if (!safeFile(st) || st.size > MAX_STATE) return false;
			try { dates = json(readfile(statePath, MAX_STATE)); } catch (_) { return false; }
			if (type(dates) != 'array') return false;
		}
		let days = {};
		for (let date in dates) {
			let number = dayNumber(date);
			if (number == null) return false;
			days[date] = number;
		}
		closed = days;
		return true;
	}

	function saveClosed(dates, journalBytes) {
		let row = sprintf('%J', keys(dates));
		let st = lstat(statePath);
		if (length(row) > MAX_STATE || (st != null && !safeFile(st)) || lstat(pendingPath) != null)
			return 'unavailable';
		if (journalBytes + (st?.size ?? 0) + length(row) > MAX_TOTAL) return 'total_full';
		let fd = open(pendingPath, 'wxe', 0o600);
		if (fd == null) return 'unavailable';
		let written = writeComplete(fd, row, length(row));
		let complete = fd.close();
		return written && complete && rename(pendingPath, statePath) ? 'ok' : 'unavailable';
	}

	function scan(today, st, prune) {
		let names = lsdir(dir);
		if (names == null || !loadClosed()) return 'unavailable';
		let pending = lstat(pendingPath);
		if (pending != null) {
			if (!safeFile(pending) || pending.size > MAX_STATE) return 'unavailable';
			if (!permitted()) return 'paused';
			if (!unlink(pendingPath)) return 'unavailable';
		}
		let cutoff = today - 29, nextTotal = 0;
		for (let name in names) {
			let m = length(name) == 23 ? match(name, /^events-([0-9]{4}-[0-9]{2}-[0-9]{2})\.jsonl$/) : null;
			let ordinal = m == null ? null : dayNumber(m[1]);
			if (ordinal == null && name != LEGACY[0] && name != LEGACY[1]) continue;
			let path = dir + '/' + name, file = lstat(path);
			if (file == null) return 'unavailable';
			if (file.type != 'file') continue;
			if (prune && ordinal != null && ordinal < cutoff && safeFile(file)) {
				if (!permitted()) return 'paused';
				if (!unlink(path)) return 'unavailable';
				continue;
			}
			// Even unsafe regular files with managed names consume space; never mutate them.
			nextTotal += file.size;
		}
		let retained = {}, expired = false;
		for (let date in keys(closed)) {
			if (closed[date] >= cutoff) retained[date] = closed[date];
			else expired = true;
		}
		if (prune && expired) {
			if (!permitted()) return 'paused';
			let result = saveClosed(retained, nextTotal);
			if (result == 'ok') closed = retained;
			else if (result != 'total_full') return result;
		}
		let scanned = lstat(dir);
		if (!sameDirectory(scanned, st)) return 'unavailable';
		total = nextTotal;
		checkedDay = today;
		return 'ok';
	}

	function maintain(today, force) {
		let ordinal = dayNumber(today);
		if (ordinal == null) return 'paused';
		if (!force && checkedDay == ordinal) return 'ok';
		if (!permitted()) return 'paused';
		let st = privateDirectory(dir, true);
		return st == null ? 'unavailable' : scan(ordinal, st, true);
	}

	function append(event, today) {
		let date = eventDate(event), ordinal = dayNumber(date), current = dayNumber(today);
		if (ordinal == null || current == null || ordinal > current || ordinal < current - 29)
			return 'ignored';
		let row = sprintf('%J\n', event), lengthRow = length(row);
		if (lengthRow > MAX_RECORD) return 'ignored';

		if (!permitted()) return 'paused';
		let st = privateDirectory(dir, true);
		if (st == null) return 'unavailable';
		// Manual restores can change the total within one timestamp tick of lstat().
		// Enumerate immediately before each rate-limited write, not on idle ticks.
		let scanStatus = scan(current, st, checkedDay != current);
		if (scanStatus != 'ok') return scanStatus;
		if (closed[date] != null) return 'ignored';
		let name = 'events-' + date + '.jsonl', path = dir + '/' + name;
		let file = lstat(path);
		if (file != null && !safeFile(file)) return 'unavailable';
		let end = file?.size ?? 0, offset = end;
		let fd = null;
		if (end > 0 && end <= MAX_DAY) {
			fd = open(path, 'r+e');
			if (fd == null) return 'unavailable';
			offset = tailOffset(fd, end);
			if (offset == null) {
				fd.close();
				return 'unavailable';
			}
		}
		let nextSize = offset + lengthRow;
		if (nextSize > MAX_DAY) {
			if (fd != null && !fd.close()) return 'unavailable';
			if (!permitted()) return 'paused';
			closed[date] = ordinal;
			let result = saveClosed(closed, total);
			if (result != 'ok') {
				delete closed[date];
				return result;
			}
			return 'day_full';
		}
		if (total - end + nextSize > JOURNAL_BUDGET) {
			if (fd != null && !fd.close()) return 'unavailable';
			return 'total_full';
		}
		if (!permitted()) {
			if (fd != null) fd.close();
			return 'paused';
		}
		if (fd == null) fd = open(path, file == null ? 'w+xe' : 'r+e', 0o600);
		if (fd == null) return 'unavailable';
		let written = (offset == end || fd.truncate(offset)) &&
			fd.seek(offset) && writeComplete(fd, row, nextSize);
		let complete = fd.close();
		if (!written || !complete) {
			if (file == null) unlink(path);
			return 'unavailable';
		}
		return 'ok';
	}

	return { maintain, append };
}

export { incidentStore };