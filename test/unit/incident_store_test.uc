import { assert, assertEq, run, test } from '../harness.uc';
import { chmod, chown, lsdir, lstat, mkdir, open, readfile, rmdir, symlink, unlink } from 'fs';
import { incidentStore } from '../../src/runtime/incident-store.uc';
import { nonce } from '../../src/runtime/private-store.uc';

const TODAY = '2026-06-30', YESTERDAY = '2026-06-29';
const DAY_LIMIT = 512 * 1024, LEGACY_LIMIT = 256 * 1024;
const parent = getenv('MB_INCIDENT_TEST_DIR') ?? '/tmp';
assert(parent == '/tmp' || (match(parent, /^\/tmp\/[a-zA-Z0-9_.-]+$/) && parent != '/tmp/.' && parent != '/tmp/..'));
const base = parent + '/mb-incident-test-' + nonce();
assert(mkdir(base, 0o700), 'failed to create incident storage test fixture');
if (lstat(base).uid != 0) {
	rmdir(base);
	die('run incident storage tests as root in the test image');
}
let nextFixture = 0;

function fixture() {
	let root = base + '/' + ++nextFixture, dir = root + '/diagnostics';
	assert(mkdir(root, 0o700));
	return { root, dir, store: incidentStore(dir) };
}

function dayPath(dir, date) {
	return dir + '/events-' + date + '.jsonl';
}

function event(date, hour) {
	return { time: date + 'T' + (hour ?? '10:00:00'), component: 'kernel', event: 'oom' };
}

function row(value) {
	return sprintf('%J\n', value);
}

function write(path, bytes) {
	let fd = open(path, 'wxe', 0o600);
	assert(fd != null);
	assertEq(fd.write(bytes), length(bytes));
	assert(fd.close());
}

function sizeFile(path, size, newline) {
	let fd = open(path, 'we', 0o600);
	assert(fd != null);
	assert(fd.truncate(size));
	if (newline) assert(fd.seek(size - 1) && fd.write('\n') == 1);
	assert(fd.close());
}

test('routes events by local calendar date and ignores unknown, invalid, old and future dates', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assertEq(store.maintain(null, true), 'paused');
	assertEq(store.append(event(TODAY), null), 'ignored');
	assertEq(lstat(dir), null);
	for (let value in [{}, { time: 20 }, event('2026-06-31'), event('2026-02-29'), event('0000-01-01'),
		event('2026-05-31'), event('2026-07-01'), event(TODAY, '24:00:00'), event(TODAY, '00:60:00'),
		event(TODAY, '00:00:00Z'), { ...event(TODAY), oversized: sprintf('%1024s', '') }])
		assertEq(store.append(value, TODAY), 'ignored');
	assertEq(lstat(dir), null);
	let morning = event(TODAY, '00:00:00'), late = event(YESTERDAY, '23:59:59');
	assertEq(store.append(morning, TODAY), 'ok');
	assertEq(store.append(late, TODAY), 'ok');
	assertEq(readfile(dayPath(dir, TODAY)), row(morning));
	assertEq(readfile(dayPath(dir, YESTERDAY)), row(late));
	assertEq(lstat(dir).mode & 0o7777, 0o700);
	let st = lstat(dayPath(dir, TODAY));
	assertEq([st.uid, st.mode & 0o7777, st.nlink], [0, 0o600, 1]);
});

test('maintenance prunes only strictly expired exact dates, with no incoming events', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assert(mkdir(dir, 0o700));
	let expired = dayPath(dir, '2026-05-31'), boundary = dayPath(dir, '2026-06-01');
	let malformed = dayPath(dir, '2026-02-30'), future = dayPath(dir, '2026-07-10');
	let unrelated = [malformed, future, dir + '/events.jsonl', dir + '/events.jsonl.1', dir + '/events.jsonl.2',
		dir + '/events-2026-05-31.jsonl.bak'];
	for (let path in [expired, boundary, ...unrelated]) write(path, 'keep\n');
	assertEq(store.maintain(null), 'paused');
	assertEq(readfile(expired), 'keep\n');
	assertEq(store.maintain(TODAY), 'ok');
	assertEq(lstat(expired), null);
	assertEq(readfile(boundary), 'keep\n');
	write(expired, 'again\n');
	assertEq(store.maintain(TODAY), 'ok');
	assertEq(readfile(expired), 'again\n');
	assertEq(store.maintain(TODAY, true), 'ok');
	assertEq(lstat(expired), null);
	assertEq(store.maintain('2026-07-01'), 'ok');
	assertEq(lstat(boundary), null);
	for (let path in unrelated) assertEq(readfile(path), 'keep\n');
});

test('retention crosses a leap day without relying on epoch time or timezone', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assertEq(store.append(event('2024-02-29'), '2024-03-29'), 'ok');
	assertEq(store.append(event('2024-02-28'), '2024-03-29'), 'ignored');
	assertEq(store.maintain('2024-03-30'), 'ok');
	assertEq(lstat(dayPath(dir, '2024-02-29')), null);
	assertEq(store.append(event('1900-02-29'), '1900-03-01'), 'ignored');
	assertEq(store.append(event('2000-02-29'), '2000-03-01'), 'ok');
});

test('rejects unsafe directory ancestors, file modes, ownership, symlinks and hardlinks', function() {
	let f = fixture(), root = f.root, dir = f.dir, store = f.store;
	let foreign = root + '/foreign';
	write(foreign, 'untouched\n');
	assert(symlink(root, root + '/alias'));
	assertEq(incidentStore(root + '/alias/diagnostics').maintain(TODAY), 'unavailable');
	assert(chmod(root, 0o777));
	assertEq(store.maintain(TODAY), 'unavailable');
	assertEq(lstat(dir), null);
	assert(chmod(root, 0o700));
	assert(mkdir(dir, 0o755));
	assertEq(store.maintain(TODAY), 'unavailable');
	assert(chmod(dir, 0o700));

	let liveLink = dayPath(dir, TODAY), oldLink = dayPath(dir, '2026-05-31');
	let liveHard = dayPath(dir, YESTERDAY), oldHard = dayPath(dir, '2026-05-30');
	let wrongMode = dayPath(dir, '2026-06-28'), wrongUid = dayPath(dir, '2026-06-27');
	assert(symlink(foreign, liveLink) && symlink(foreign, oldLink));
	assertEq(system('ln ' + foreign + ' ' + liveHard), 0);
	assertEq(system('ln ' + foreign + ' ' + oldHard), 0);
	write(wrongMode, 'wrong mode\n');
	write(wrongUid, 'wrong uid\n');
	assert(chmod(wrongMode, 0o644) && chown(wrongUid, 65534));
	assertEq(store.maintain(TODAY), 'ok');
	assertEq(lstat(oldLink).type, 'link');
	assertEq(lstat(oldHard).nlink, 3);
	for (let date in [TODAY, YESTERDAY, '2026-06-28', '2026-06-27'])
		assertEq(store.append(event(date), TODAY), 'unavailable');
	assertEq(readfile(foreign), 'untouched\n');
});

test('recovers a torn bounded tail without touching earlier complete lines', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assert(mkdir(dir, 0o700));
	let path = dayPath(dir, TODAY), first = event(TODAY), second = event(TODAY, '16:31:32');
	write(path, row(first) + '{"partial');
	assertEq(store.append(second, TODAY), 'ok');
	assertEq(readfile(path), row(first) + row(second));
});

test('a rejected daily row permanently closes that retained date across daemon restart', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assert(mkdir(dir, 0o700));
	let small = event(TODAY), large = { ...small, reason: 'an extra field' };
	let path = dayPath(dir, TODAY), size = DAY_LIMIT - length(row(small));
	sizeFile(path, size, true);
	assertEq(store.append(large, TODAY), 'day_full');
	assertEq(lstat(path).size, size);
	assertEq(store.append(small, TODAY), 'ignored');
	store = incidentStore(dir);
	assertEq(store.append(small, TODAY), 'ignored');
	assertEq(lstat(path).size, size);
	assertEq(json(readfile(dir + '/.closed-days.json')), [TODAY]);

	let tomorrow = '2026-07-01', other = event(tomorrow), next = dayPath(dir, tomorrow);
	sizeFile(next, DAY_LIMIT - length(row(other)), true);
	assertEq(store.append(other, tomorrow), 'ok');
	assertEq(lstat(next).size, DAY_LIMIT);
	assertEq(store.append(other, tomorrow), 'day_full');
	assertEq(lstat(next).size, DAY_LIMIT);
});

test('future files and both legacy names count towards the total; external free-up resumes appending', function() {
	let f = fixture(), dir = f.dir, store = f.store;
	assert(mkdir(dir, 0o700));
	for (let i = 1; i <= 31; i++) sizeFile(dayPath(dir, sprintf('2026-07-%02d', i)), DAY_LIMIT);
	sizeFile(dir + '/events.jsonl', LEGACY_LIMIT);
	sizeFile(dir + '/events.jsonl.1', LEGACY_LIMIT);
	sizeFile(dir + '/events.jsonl.2', 2 * DAY_LIMIT);
	assertEq(store.append(event(TODAY), TODAY), 'total_full');
	assertEq(lstat(dayPath(dir, TODAY)), null);
	assertEq(length(lsdir(dir)), 34);
	assertEq(lstat(dir + '/events.jsonl').size, LEGACY_LIMIT);
	assertEq(lstat(dir + '/events.jsonl.1').size, LEGACY_LIMIT);
	assertEq(lstat(dayPath(dir, '2026-07-01')).size, DAY_LIMIT);
	let record = row(event(TODAY));
	// Room for the current and in-flight closure marker is part of the 16 MiB cap.
	sizeFile(dayPath(dir, '2026-07-01'), DAY_LIMIT - 8192 - length(record));
	assertEq(store.append(event(TODAY), TODAY), 'ok');
	assertEq(store.append(event(TODAY), TODAY), 'total_full');
	assertEq(readfile(dayPath(dir, TODAY)), record);
	assert(unlink(dayPath(dir, '2026-07-31')));
	assertEq(store.append(event(TODAY), TODAY), 'ok');
	assertEq(readfile(dayPath(dir, TODAY)), record + record);
});

test('withdrawn clock permission prevents expiry and file creation', function() {
	let dir = fixture().dir, allowed = false;
	let store = incidentStore(dir, function() { return allowed; });
	assertEq(store.maintain(TODAY), 'paused');
	assertEq(store.append(event(TODAY), TODAY), 'paused');
	assertEq(lstat(dir), null);
	assert(mkdir(dir, 0o700));
	let expired = dayPath(dir, '2026-05-31');
	write(expired, 'keep\n');
	assertEq(store.maintain(TODAY), 'paused');
	assertEq(readfile(expired), 'keep\n');
	allowed = true;
	assertEq(store.maintain(TODAY), 'ok');
	assertEq(lstat(expired), null);
});

function cleanup(path) {
	if (lstat(path)?.type != 'directory') return unlink(path);
	let ok = true;
	for (let name in lsdir(path) ?? []) if (!cleanup(path + '/' + name)) ok = false;
	return rmdir(path) && ok;
}

let result = run();
assert(cleanup(base), 'failed to remove incident store fixture');
exit(result);
