import { readfile, rmdir, unlink } from 'fs';
import { domainName, domainRuleChanges, dnsErrors } from '../lib/corporate.uc';
import { MAX_DIG_OUTPUT, parseDig } from '../lib/corporate-dns.uc';
import { nonce, privateDirectory } from './private-store.uc';

const ROOT = '/tmp/mb-runtime';
const MAX_NAMES = 32;
const DIG_MISSING_EXIT = 69;
const DIG_CHECK = 'command -v dig >/dev/null 2>&1 || exit ' + DIG_MISSING_EXIT;

function lookupDomains(sh, names, localAddresses) {
	let answers = {};
	for (let raw in names) {
		let name = domainName(raw);
		if (name != null) answers[name] = { error: 'dns_unavailable' };
	}
	let unique = keys(answers);
	if (!length(unique)) return answers;
	if (length(unique) > MAX_NAMES) {
		for (let name in unique) answers[name] = { error: 'dns_too_large' };
		return answers;
	}
	if (!privateDirectory(ROOT)) return answers;
	let directory = ROOT + '/dns-' + nonce();
	if (!privateDirectory(directory)) return answers;
	function run() {
		let script = ['umask 077', 'export LC_ALL=C', 'ulimit -f 256 || exit 125'];
		// Each child has its own output file and timeout; they all start before the
		// first wait, and we only wait for PIDs created by this batch. The kernel
		// file-size limit bounds disk use even if dig cannot return normal output.
		for (let i = 0; i < length(unique); i++) {
			push(script, 'timeout --foreground -k 1 4 dig -r ' + sh.shq(unique[i] + '.') +
				' IN A +nosearch +time=2 +tries=1 +noall +comments +answer >' +
				sh.shq(directory + '/' + i) + ' 2>&1 &', 'p' + i + '=$!');
		}
		for (let i = 0; i < length(unique); i++)
			push(script, 'wait "$p' + i + '"; printf "%s\\n" "$?"');
		let batch = sh.runBounded(DIG_CHECK + '; exec timeout -k 1 6 sh -c ' +
			sh.shq(join('\n', script)), MAX_NAMES * 4);
		if (!batch.ok) {
			if (batch.code == DIG_MISSING_EXIT)
				for (let name in unique) answers[name] = { error: 'dns_tool_missing' };
			else if (batch.code == 124 || batch.code == 137)
				for (let name in unique) answers[name] = { error: 'dns_timeout' };
			return;
		}
		let codes = split(trim(batch.out), '\n');
		if (length(codes) != length(unique)) return;
		for (let i = 0; i < length(unique); i++) {
			let out = readfile(directory + '/' + i, MAX_DIG_OUTPUT + 1) || '', code = int(codes[i]);
			if (length(out) > MAX_DIG_OUTPUT) answers[unique[i]] = { error: 'dns_too_large' };
			else if (code == 124 || code == 137 || code == 9) answers[unique[i]] = { error: 'dns_timeout' };
			else if (code == 0) answers[unique[i]] = parseDig(unique[i], out, localAddresses);
			else answers[unique[i]] = { error: 'dns_failed' };
		}
	}
	try { run(); } catch (e) {
		for (let name in unique) answers[name] = { error: 'dns_unavailable' };
	}
	for (let i = 0; i < length(unique); i++) unlink(directory + '/' + i);
	rmdir(directory);
	return answers;
}

function validateDomains(sh, rules, previous, localAddresses, id) {
	let changes = domainRuleChanges(rules, previous, id);
	let answers = length(changes.resolve) ? lookupDomains(sh, map(changes.resolve, function(rule) {
		return rule.address;
	}), localAddresses) : {};
	let items = dnsErrors(changes.resolve, answers);
	// Same-address edits need the tool, not a new live DNS answer.
	if (length(changes.check)) {
		let missing = length(changes.resolve) ? items[0]?.code == 'dns_tool_missing' :
			sh.runBounded(DIG_CHECK, 0).code == DIG_MISSING_EXIT;
		if (missing)
			for (let rule in changes.check) push(items, { id: rule.id, field: 'address', code: 'dns_tool_missing' });
	}
	return { answers, items };
}

export { lookupDomains, validateDomains };
