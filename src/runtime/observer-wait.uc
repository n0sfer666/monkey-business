function waitForRound(deadline, clock, pause) {
	while (true) {
		let remaining = deadline - clock();
		if (remaining <= 0) return;
		pause(min(200, int(remaining * 1000)));
	}
}

export { waitForRound };
