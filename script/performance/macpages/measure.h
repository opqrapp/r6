#pragma once
#include "metrics.h"
#include <string.h>

static inline uint64_t tick(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static inline void start_csv(void) {
    puts("model,rows,page,load_ns,split_ns,encode_ns,rss_bytes,peak_rss_bytes,footprint_bytes");
}

static inline uint64_t seek_page(uint64_t total, uint64_t i) {
    assert(total >= 256 && total <= 1000000000 && total % 256 == 0);
    uint64_t pages = total / 256;
    if (i == 1000) return 0;
    if (i == 1001) return pages / 2;
    if (i == 1002) return pages - 1;
    assert(i < 1000);
    return (i * 104729) % pages;
}

// Check every output byte outside the timed path, including the inserted blank row.
static inline void report_page(const char *model, uint64_t rows, uint64_t page,
                              uint64_t load, uint64_t split, uint64_t encode,
                              const uint8_t *output, size_t size) {
    static const char prefix[] = "다음 회의 준비다음 회의 준비다음 회의 준비기록 번호 ";
    const size_t n = sizeof(prefix) - 1;
    assert(size == 256 * (n + 11));
    const uint8_t *p = output;
    for (int i = 0; i < 256; ++i) {
        if (i > 0) assert(*p++ == '\n');
        if (i == 1) assert(*p++ == '\n');
        assert(memcmp(p, prefix, n) == 0);
        p += n;
        uint64_t number = 0;
        for (int j = 0; j < 10; ++j) {
            unsigned digit = *p++ - '0';
            assert(digit < 10);
            number = number * 10 + digit;
        }
        assert(number == page * 256 + i);
    }
    assert(p == output + size);
    task_vm_info_data_t info = sample_process();
    printf("%s,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%llu\n", model, rows, page,
           load, split, encode, info.resident_size, info.resident_size_peak, info.phys_footprint);
}
