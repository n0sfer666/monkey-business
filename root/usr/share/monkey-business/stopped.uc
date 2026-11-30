// Called after procd stop while the caller holds the mutation lock.
import * as sh from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/shell.uc';
import { endTransition } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate-transition.uc';
import { unlink, readfile } from 'fs';
import * as socket from 'socket';
import { SETS, POLICY, LIMIT, setsSnapshot } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/corporate.uc';
import { privateJson, atomicPrivate } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/private-store.uc';
import { stopDirectDns } from '/usr/share/rpcd/ucode/lib/monkey-business/runtime/direct-dns.uc';
let end = +split(readfile('/proc/uptime'), ' ')[0] + 7;
while (length(trim(readfile('/sys/fs/cgroup/monkey-business-engines/live/cgroup.procs') || ''))) {
 if (+split(readfile('/proc/uptime'), ' ')[0] >= end) exit(1);
 socket.poll(20);
}
unlink('/tmp/mb-runtime/health.json');
if (ARGV[0] == '1') { atomicPrivate('/tmp/mb-runtime/routing-error.json', '{"error":"stop_failed"}'); exit(1); }
let keepDns = ARGV[1] == '1';
if (!keepDns && !stopDirectDns(sh)) {
 atomicPrivate('/tmp/mb-runtime/routing-error.json', '{"error":"direct_dns_stop_failed"}');
 exit(1);
}
let policy = privateJson(POLICY, LIMIT);
if (policy != null && !keepDns) {
 for (let id in policy.policies) policy.policies[id] = { ...policy.policies[id], route: 'direct', reason: 'vpn_off', reset: false };
 policy.direct_dns = {};
 if (!atomicPrivate(SETS, setsSnapshot(policy.rules || [], policy.policies, policy.dns))) { unlink(POLICY); exit(1); }
 if (!atomicPrivate(POLICY, sprintf('%J', policy))) { unlink(POLICY); exit(1); }
}

let error = privateJson('/tmp/mb-runtime/routing-error.json', 4096);
if (error != null && error.error == 'stop_failed') unlink('/tmp/mb-runtime/routing-error.json');

if (endTransition(sh) != null) exit(1);
