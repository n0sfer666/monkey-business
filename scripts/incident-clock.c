#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <sys/timex.h>
#include <time.h>

#define NS INT64_C(1000000000)
#define MAX_SECONDS INT64_C(9000000000)

enum { UNCONFIRMED, HOLDOVER, SYNCHRONIZED };

struct sample {
	int64_t before, wall, after;
	int quality;
};

static int take_sample(struct sample *out)
{
	struct timespec start, end;
	struct timex state = {0};
	if (clock_gettime(CLOCK_MONOTONIC, &start) != 0)
		return 0;

	/* modes == 0 queries the running kernel; it does not adjust the clock. */
	int result = adjtimex(&state);
	if (result < 0 || (state.status & STA_CLOCKERR) || clock_gettime(CLOCK_MONOTONIC, &end) != 0)
		return 0;

	if (result != TIME_ERROR && !(state.status & STA_UNSYNC))
		out->quality = SYNCHRONIZED;
	else if ((state.status & STA_PLL) && state.maxerror >= 16000000)
		/* Older BusyBox leaves maxerror saturated even after disciplining the PLL. */
		out->quality = HOLDOVER;
	else
		out->quality = UNCONFIRMED;

	if (state.time.tv_sec <= 0 || state.time.tv_sec > MAX_SECONDS ||
	    start.tv_sec < 0 || end.tv_sec > MAX_SECONDS)
		return 0;
	int64_t fraction = state.time.tv_usec * ((state.status & STA_NANO) ? INT64_C(1) : INT64_C(1000));
	if (fraction < 0 || fraction >= NS)
		return 0;

	out->before = start.tv_sec * NS + start.tv_nsec;
	out->wall = state.time.tv_sec * NS + fraction;
	out->after = end.tv_sec * NS + end.tv_nsec;
	return 1;
}

static int coherent_sample(struct sample *latest)
{
	struct sample first;
	if (!take_sample(&first) || !take_sample(latest))
		return 0;

	return latest->before >= first.after && latest->after - first.before <= 10000000 &&
	       latest->wall - latest->after <= first.wall - first.before + 1000 &&
	       first.wall - first.after <= latest->wall - latest->before + 1000;
}

int main(int argc, char **argv)
{
	int attempts = 1;
	if (argc == 2 && strcmp(argv[1], "--await") == 0)
		attempts = 40;
	else if (argc != 1)
		return 2;

	struct sample latest;
	const struct timespec delay = {.tv_nsec = 25000000};
	for (int i = 1; i <= attempts; i++) {
		if (coherent_sample(&latest) &&
		    (latest.quality == SYNCHRONIZED || (i == attempts && latest.quality == HOLDOVER)))
			return printf("%" PRId64 " %" PRId64 " %" PRId64 " %d\n",
				      latest.before, latest.wall, latest.after, latest.quality) < 0;
		if (i < attempts)
			nanosleep(&delay, NULL);
	}
	return 1;
}
