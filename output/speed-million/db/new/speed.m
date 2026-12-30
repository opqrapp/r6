#import <Foundation/Foundation.h>
#import "outline.h"
#include <time.h>

static uint64_t start;
void r6_timer_start(void) { start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }
void r6_timer_stop(uint64_t index) {
    uint64_t elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start;
    const char *keys[] = {"create", "read", "partial", "full", "list"};
    if (index >= 5) abort();
    printf("%s %.6f\n", keys[index], elapsed / 1e6);
}
void r6_issue(const uint8_t *text, size_t length) { fprintf(stderr, "%.*s\n", (int)length, text); }

int main(void) {
    @autoreleasepool {
        if (blood_thread_enter() != 0) return 1;
        bool success = r6_speed();
        if (blood_last_trap_code()) return 2;
        blood_thread_leave();
        return success ? 0 : 3;
    }
}
