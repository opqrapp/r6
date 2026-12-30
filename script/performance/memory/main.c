#include "outline.h"
#include "metrics.h"
#include <stdlib.h>

int main(int argc, char **argv) {
    assert(argc == 2 && blood_thread_enter() == 0);
    uint64_t count = strtoull(argv[1], NULL, 10);
    assert(count >= 102 && count <= 1000000);
    report_model("blood", count, 0, 0, 0, "start", 0);
    uint64_t sizes[3] = {0};
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t doc = r6_measure_model(count, sizes, 3);
    uint64_t loaded = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    assert(doc && !blood_last_trap_code() && sizes[2] == count * 101 - 1);
    report_model("blood", count, sizes[0], sizes[1], sizes[2], "model", loaded - start);
    uint64_t before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint64_t after = r6_measure_split(doc);
    uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    assert(after == count + 1 && !blood_last_trap_code());
    report_model("blood", count, sizes[0], sizes[1], sizes[2], "split", end - before);
    blood_thread_leave();
}
