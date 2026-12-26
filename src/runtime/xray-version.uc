function xrayVersion(sh) {
	let result = sh.runCapture('timeout 2 /usr/bin/xray version 2>/dev/null');
	return result.ok ? sh.firstLine(result.out) : null;
}

export { xrayVersion };
