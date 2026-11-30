import { mkdir, rmdir, unlink } from 'fs';
import { assert, assertEq, run, test } from '../harness.uc';
import { incidentClock } from '../../src/runtime/incident-clock.uc';
import { nonce } from '../../src/runtime/private-store.uc';

const BOOT = 'af272dd0-ace1-4fc3-a60d-0e8a0c3192d7';
const OTHER_BOOT = 'a364600e-b778-4abc-8534-e15a96d68fbc';

function fixture(use) {
	const root = (getenv('MB_INCIDENT_TEST_DIR') ?? '/tmp') + '/mb-incident-clock-' + nonce();
	assert(mkdir(root, 0o700));
	let sample = null, mono = 0;
	function next(epoch, quality, elapsed) {
		mono += (elapsed ?? 1) * 1000000000;
		sample = epoch == null ? null : { before: mono, wall: epoch * 1000000000, after: mono,
			quality: quality ?? 2 };
	}
	function reader(boot) { return incidentClock(boot ?? BOOT, root, function() { return sample; }); }
	let failed = null;
	try { use({ next, reader }); } catch (e) { failed = e; }
	unlink(root + '/incident-clock.json');
	rmdir(root);
	if (failed != null) die(failed.message);
}

test('a currently synchronized kernel can be used after a mid-boot install', function() {
	fixture(function(f) {
		let read = f.reader();
		assertEq(read(), null);
		f.next(1800000000);
		let first = read();
		assertEq([first.epoch, first.since], [1800000000, 1800000000]);
		f.next(1800000001);
		let second = f.reader()();
		assertEq([second.since, second.era], [first.since, first.era]);
		assertEq(f.reader(OTHER_BOOT)().since, 1800000001);
	});
});

test('unsynchronized kernel always pauses, even when wall time subsequently returns', function() {
	fixture(function(f) {
		let read = f.reader();
		f.next(1800000000);
		let first = read();
		f.next(null);
		assertEq(read(), null);
		assertEq(f.reader()(), null);
		f.next(1800000002);
		let fresh = read();
		assertEq(fresh.since, 1800000002);
		assert(fresh.era != first.era);
	});
});

test('an observed discontinuity creates a new synchronized era, not a stale replay window', function() {
	fixture(function(f) {
		f.next(1800000000);
		let read = f.reader(), first = read();
		for (let epoch in [2000000000, 1700000000]) {
			f.next(epoch);
			let next = read();
			assertEq([next.epoch, next.since], [epoch, epoch]);
			assert(first.era != next.era);
			first = next;
		}
	});
});

test('legacy NTP holdover preserves only the already synchronized monotonic era', function() {
	fixture(function(f) {
		let read = f.reader();
		f.next(1800000000, 1);
		assertEq(read(), null);
		f.next(1800000001, 2);
		let first = read();
		f.next(1800000002, 1);
		let holdover = f.reader()();
		assertEq([holdover.since, holdover.era], [first.since, first.era]);
		f.next(1900000000, 1);
		assertEq(read(), null);
		assertEq(f.reader()(), null);
		f.next(1800000004, 2);
		assertEq(read().since, 1800000004);
	});
});

test('legacy holdover expires after 8192 seconds even across collector restart', function() {
	fixture(function(f) {
		let read = f.reader();
		f.next(1800000000, 2);
		let first = read();
		f.next(1800008191, 1, 8191);
		assertEq(f.reader()().era, first.era);
		f.next(1800008192, 1);
		assertEq(f.reader()(), null);
		f.next(1800008193, 2);
		assert(f.reader()().era != first.era);
	});
});

exit(run());
