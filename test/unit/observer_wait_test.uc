import { test, assertEq, run } from '../harness.uc';
import { waitForRound } from '../../src/runtime/observer-wait.uc';

test('observer starts the next cycle when the clock crosses the deadline', function() {
	let times = [ 9.75, 10.01 ], waits = [];
	waitForRound(10, function() { return shift(times); }, function(ms) { push(waits, ms); });
	assertEq(waits, [ 200 ]);
	assertEq(times, []);
});

test('observer never waits on an already elapsed deadline', function() {
	let waits = [];
	waitForRound(10, function() { return 10; }, function(ms) { push(waits, ms); });
	assertEq(waits, []);
});

exit(run());
