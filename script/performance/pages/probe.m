#import <Foundation/Foundation.h>
#include "outline.h"
#include "../memory/metrics.h"

uint64_t r6_page_now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
void r6_page_error(const uint8_t *text, size_t length) { fprintf(stderr,"%.*s\n",(int)length,text); }
void r6_page_sample(uint64_t total, uint64_t index, uint64_t load, uint64_t split, uint64_t layout) {
    if (layout) printf("layout,%llu,%llu,%llu\n", total, index, layout);
    report_model("blood-pages", total, index, load, split, "load+split", load + split);
}
int main(int argc, char **argv) {
    if (argc < 2 || argc > 3 || blood_thread_enter()) return 1;
    puts("model,rows,page,load_ns,split_ns,step,ms,rss_bytes,peak_rss_bytes,footprint_bytes");
    @autoreleasepool {
        if (!r6_page_probe((uint8_t *)argv[1],strlen(argv[1]),argc==3) || blood_last_trap_code()) return 2;
    }
    blood_thread_leave();
}
