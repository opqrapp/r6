#import "R6Pages.h"
#import "metrics.h"
int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc==3);
        NSURL *input = [NSURL fileURLWithPath:@(argv[1])];
        NSURL *output = [NSURL fileURLWithPath:@(argv[2])];
        uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        assert(R6ImportPages(input,output,NULL));
        uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)-start;
        task_vm_info_data_t vm=sample_process();
        puts("operation,ms,peak_rss_bytes,footprint_bytes");
        printf("import,%.6f,%llu,%llu\n",elapsed/1e6,vm.resident_size_peak,vm.phys_footprint);
    }
}
