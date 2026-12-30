#include "outline.h"
#include <stdio.h>
#include <time.h>
#include <assert.h>
static uint64_t times[3];
static int indexOfTime;
void r6_file_timer_mark(void) {
    assert(indexOfTime < 3);
    times[indexOfTime++] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}
int main(void) {
    static uint8_t bytes[67108864];
    assert(!blood_thread_enter());
    FILE *f=fopen("short.r6","rb");
    assert(f);
    size_t n=fread(bytes,1,sizeof(bytes),f);
    assert(feof(f));
    fclose(f);
    assert(r6_measure_file(bytes,n) && !blood_last_trap_code());
    printf("%llu %llu\n",times[1]-times[0],times[2]-times[1]);
    blood_thread_leave();
}
