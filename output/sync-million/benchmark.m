#import <Foundation/Foundation.h>
#import "outline.h"
#include <mach/mach.h>
#include <time.h>

static uint64_t start;
void r6_sync_stage(const uint8_t *text, size_t length) {
    uint64_t end = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count)==KERN_SUCCESS);
    printf("%.*s %.3f ms %.2f MiB peak %.2f MiB footprint\n", (int)length, text, (end-start)/1e6,
           vm.resident_size_peak/1048576.,vm.phys_footprint/1048576.);
    fflush(stdout);
    start = end;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2 || blood_thread_enter() != 0) return 1;
        start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
        bool success = r6_sync_million((const uint8_t *)argv[1],strlen(argv[1]));
        if (blood_last_trap_code()) return 2;
        blood_thread_leave();
        return success ? 0 : 3;
    }
}
