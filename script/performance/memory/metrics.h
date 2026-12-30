#pragma once
#include <assert.h>
#include <mach/mach.h>
#include <stdio.h>
#include <time.h>

// Process-wide counters. Peak RSS includes all earlier phases in this process.
static inline task_vm_info_data_t sample_process(void) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    assert(result == KERN_SUCCESS && count >= TASK_VM_INFO_REV1_COUNT);
    return info;
}

static inline void report_model(const char *model, uint64_t rows, uint64_t row_bytes,
                                uint64_t index_bytes, uint64_t page_bytes, const char *step,
                                uint64_t elapsed_ns) {
    task_vm_info_data_t info = sample_process();
    printf("%s,%llu,%llu,%llu,%llu,%s,%.6f,%llu,%llu,%llu\n",
           model, rows, row_bytes, index_bytes, page_bytes, step, elapsed_ns / 1e6,
           info.resident_size, info.resident_size_peak, info.phys_footprint);
    fflush(stdout);
}
