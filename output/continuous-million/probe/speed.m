#import <Foundation/Foundation.h>
#import "outline.h"
#include <time.h>

static uint64_t start;
#include <mach/mach.h>
void r6_timer_start(void) { start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }
void r6_timer_stop(uint64_t index) {
    uint64_t elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start;
    const char *keys[] = {"open", "load", "split", "insert", "delete"};
    if (index >= 5) abort();
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count)==KERN_SUCCESS);
    printf("%s %.6f %llu %llu\n", keys[index], elapsed / 1e6, vm.resident_size_peak, vm.phys_footprint);
    fflush(stdout);
}
void r6_issue(const uint8_t *text, size_t length) { fprintf(stderr, "%.*s\n", (int)length, text); }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (blood_thread_enter() != 0) return 1;
        bool success = r6_speed((const uint8_t *)argv[1],strlen(argv[1]),argc==3);
        if (blood_last_trap_code()) return 2;
        blood_thread_leave();
        return success ? 0 : 3;
    }
}
