#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import "outline.h"
#include <time.h>

static void step(uint64_t h, int op, const char *name) {
    @autoreleasepool {
        uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        uint64_t lines = r6_bench_step(h, op);
        uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
        if (!lines || blood_last_trap_code()) abort();
        printf("%s,%.6f,%llu\n", name, ns / 1e6, lines);
        fflush(stdout);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 5 || blood_thread_enter()) return 1;
        // Match ATSApplicationFontsPath in the app. Register only in this process.
        if (!getenv("R6_SYSTEM_FONTS_ONLY")) {
            NSString *directory = [NSString stringWithUTF8String:argv[4]];
            for (NSString *suffix in @[@"Rg", @"Bd", @"Eb"]) {
                NSString *file = [NSString stringWithFormat:@"NanumSquareNeoOTF-%@.otf", suffix];
                NSURL *url = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:file]];
                CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, NULL);
            }
            if (![NSFont fontWithName:@"NanumSquareNeo-bRg" size:18]) return 4;
        }
        int count = atoi(argv[1]), runs = atoi(argv[2]);
        if (count < 256 || count > 99999 || runs < 1 || runs > 1000) return 2;
        uint64_t h = r6_bench_panes(count, atoi(argv[3]) != 0);
        if (!h || blood_last_trap_code()) return 3;
        puts("action,ms,fragments");
        step(h, 0, "split");
        for (int i = 0; i < runs; i++) step(h, 1, "focus");
        for (int i = 0; i < runs; i++) step(h, 2, "swap");
        for (int i = 0; i < runs; i++) {
            step(h, 3, "zoom");
            step(h, 3, "restore");
        }
        step(h, 4, "end");
        step(h, 1, "other");
        step(h, 4, "end");
        for (int i = 0; i < runs; i++) step(h, 1, "deep");
        blood_thread_leave();
    }
}
