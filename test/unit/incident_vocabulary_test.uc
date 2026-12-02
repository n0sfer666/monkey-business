import { test, assertEq, run } from '../harness.uc';
import { routineRpcResult } from '../../src/runtime/incident-vocabulary.uc';

test('routing_get recoverable states are not RPC incidents', function() {
	assertEq(routineRpcResult('routing_get', { error: 'policy_snapshot_missing' }), true);
	assertEq(routineRpcResult('routing_get', { runtime_error: { error: 'transition_pending' } }), true);
	assertEq(routineRpcResult('routing_get', { error: 'internal_error' }), false);
	assertEq(routineRpcResult('routing_get', { runtime_error: { error: 'apply_failed' } }), false);
	assertEq(routineRpcResult('routing_apply', { error: 'policy_snapshot_missing' }), false);
	assertEq(routineRpcResult('routing_get', null), false);
	assertEq(routineRpcResult('routing_get', { error: 'internal_error', runtime_error: { error: 'transition_pending' } }), false);
});

exit(run());
