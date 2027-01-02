
#include <time.h>
#include <stdio.h>

uint64_t dp_trash_now(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

void dp_trash_sample(uint64_t count, uint64_t iteration, uint64_t load,
                     uint64_t finish, uint64_t refresh) {
    fprintf(stderr, "trash_ns,%llu,%llu,%llu,%llu,%llu\n",
            count, iteration, load, finish, refresh);
}
