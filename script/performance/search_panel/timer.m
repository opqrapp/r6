#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import "StoreCodes.h"
#import "outline.h"
#include <assert.h>
#include <time.h>

static uint64_t requested, received, laid_out;
void dp_bench_requested(void) { requested = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
void dp_bench_received(void) { received = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
void dp_bench_laid_out(void) { laid_out = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

void dp_bench_snapshot(const uint8_t *bytes, size_t size) {
    assert(fwrite(bytes, 1, size, stderr) == size);
    fputc('\n', stderr);
}

static NSData *page, *reply;
void dp_bench_page(const uint8_t *data, size_t size) {
    page = [NSData dataWithBytes:data length:size];
}

uint64_t dp_service(uint64_t op, uint64_t id, uint64_t arg, const uint8_t *data, size_t size) {
    switch (op) {
        case HGStorePreviewResult:
            assert(arg == 42 && id < 2);
            reply = nil;
            break;
        case HGStoreStartSearch:
            assert(size > 0);
            reply = [NSData dataWithBytes:"42" length:2];
            break;
        case HGStorePollSearch:
            assert(arg == 42 && page.length);
            reply = page;
            break;
        default:
            fprintf(stderr, "Unexpected storage call %llu\n", op);
            abort();
    }
    return 1;
}

uint64_t dp_result(uint8_t *bytes, size_t count) {
    if (count) {
        assert(count == reply.length);
        memcpy(bytes, reply.bytes, count);
    }
    return reply.length;
}

static void check(uint64_t value) {
    if (!value || blood_last_trap_code()) {
        fprintf(stderr, "Search probe failed (%llu): %s\n", value, blood_last_trap_msg());
        abort();
    }
}

typedef enum { Frame, Panel, Scene, Move, Query, Refresh } Action;
typedef struct { const char *name; Action action; uint64_t handle; } Scenario;

static uint64_t sample(Scenario test, uint64_t stamp) {
    switch (test.action) {
        case Panel: return r6_panel_frame(test.handle);
        case Frame: return r6_search_frame(test.handle);
        case Scene: return r6_search_scene(test.handle, stamp);
        case Move: return r6_search_move(test.handle);
        case Query: return r6_search_query(test.handle);
        case Refresh: return r6_search_refresh(test.handle, stamp);
    }
    abort();
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2 && blood_thread_enter() == 0);
        NSString *fonts = [NSString stringWithUTF8String:argv[1]];
        for (NSString *suffix in @[@"Rg", @"Bd", @"Eb"]) {
            NSString *file = [NSString stringWithFormat:@"NanumSquareNeoOTF-%@.otf", suffix];
            NSURL *url = [NSURL fileURLWithPath:[fonts stringByAppendingPathComponent:file]];
            CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, NULL);
        }
        assert([NSFont fontWithName:@"NanumSquareNeo-bRg" size:18]);
        const uint64_t first = r6_search_setup(500, 300, false, false);
        check(first);
        const uint64_t last = r6_search_setup(500, 300, true, false);
        check(last);
        const uint64_t narrow = r6_search_setup(500, 180, false, false);
        check(narrow);
        const uint64_t history = r6_search_setup(21, 300, false, true);
        check(history);
        const uint64_t move = r6_search_setup(500, 300, false, false);
        check(move);
        const uint64_t query = r6_search_setup(2, 300, false, false);
        check(query);
        // The last setup installs the replay page for the refresh scenario.
        const uint64_t refresh = r6_search_setup(20, 300, false, false);
        check(refresh);
        Scenario tests[] = {
            {"first", Frame, first}, {"last", Frame, last}, {"narrow", Frame, narrow},
            {"history", Frame, history}, {"scene", Scene, first}, {"move", Move, move},
            {"query", Query, query}, {"refresh", Refresh, refresh},
            {"explorer", Panel, 0}, {"inbox", Panel, 0}, {"settings", Panel, 0},
            {"trash", Panel, 0}, {"shortcuts", Panel, 0}, {"organizations", Panel, 0},
            {"palette", Panel, 0}, {"update", Panel, 0}, {"file", Panel, 0}
        };
        const int length = sizeof(tests) / sizeof(tests[0]);
        for (int j = 0; j < length; j++) {
            if (tests[j].action != Panel) continue;
            const char *name = tests[j].name;
            tests[j].handle = r6_panel_setup((const uint8_t *)name, strlen(name));
            check(tests[j].handle);
        }
        uint64_t stamp = 0;
        puts("scenario,iteration,ns,output");
        for (int i = 0; i < 330; i++) {
            for (int j = 0; j < length; j++) @autoreleasepool {
                Scenario test = tests[(i + j) % length];
                stamp += 16666667;
                uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                uint64_t output = sample(test, stamp);
                uint64_t ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
                check(output);
                if (i < 30) continue;
                if (test.action == Refresh) {
                    assert(start < requested && requested < received && received < laid_out && laid_out <= start + ns);
                    printf("request,%d,%llu,%llu\n", i - 30, requested - start, output);
                    printf("receive,%d,%llu,%llu\n", i - 30, received - requested, output);
                    printf("reflow,%d,%llu,%llu\n", i - 30, laid_out - received, output);
                }
                printf("%s,%d,%llu,%llu\n", test.name, i - 30, ns, output);
            }
        }
        blood_thread_leave();
    }
}
