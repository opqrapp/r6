// Exercise the same open/save/copy/sync code as the app, without an NSWindow.
#import "R6Pages.h"
#include <mach/mach.h>
#include <time.h>
#include <assert.h>

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static void measure(const char *name, uint64_t start) {
    uint64_t elapsed = now() - start;
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &n) == KERN_SUCCESS);
    printf("%s,%.6f,%llu,%llu\n", name, elapsed/1e6, vm.resident_size_peak, vm.phys_footprint);
    fflush(stdout);
}

static R6Pages *openDoc(NSURL *url) {
    NSError *error = nil;
    R6Pages *doc = [[R6Pages alloc] initWithURL:url error:&error];
    if (!doc) { NSLog(@"%@", error); abort(); }
    return doc;
}

static NSString *line(uint64_t row) {
    return [NSString stringWithFormat:@"다음 회의 준비다음 회의 준비다음 회의 준비기록 번호 %010llu", row - 1];
}

static void verify(R6Pages *doc, uint64_t at, uint64_t original) {
    assert([doc loadRow:at error:NULL]);
    NSArray *lines = [doc.text componentsSeparatedByString:@"\n"];
    assert(doc.first <= at && lines.count == doc.count && at - doc.first < lines.count);
    assert([lines[at - doc.first] isEqual:line(original)]);
}

static void exercise(NSURL *local, NSURL *peer) {
    uint64_t start = now();
    R6Pages *a = openDoc(local);
    measure("open", start);
    uint64_t total = a.total;
    assert(total >= 10240 && total % 256 == 0);
    start = now();
    assert([a copyToURL:peer error:NULL]);
    measure("make_copy", start);
    R6Pages *b = openDoc(peer);
    R6Pages *stale = openDoc(local);
    NSString *head = a.text;
    NSString *added = [head stringByAppendingString:@"\n새 행 🌷"];
    assert([a saveText:added error:NULL] && a.total == total + 1);
    assert(![stale saveText:@"오래된 본문" error:NULL]);
    [stale close];
    verify(a, 256, 256);
    verify(a, 258, 257);
    verify(a, total + 1, total);

    verify(b, total, total);
    NSString *tail = b.text;
    NSRange last = [tail rangeOfString:@"\n" options:NSBackwardsSearch];
    NSString *shorter = [tail substringToIndex:last.location];
    assert([b saveText:shorter error:NULL] && b.total == total - 1);
    assert([a syncWithURL:peer error:NULL]);
    [a close]; [b close];
    a = openDoc(local); b = openDoc(peer);
    for (R6Pages *d in @[a,b]) {
        assert(d.total == total && d.count == 257 && [d.text isEqual:added]);
        verify(d, 258, 257);
        verify(d, total, total - 1);
        assert(![d loadRow:total + 1 error:NULL]);
    }
    // Undo both changes on opposite replicas, then alternate insert/delete
    // across distant blocks. No later block may need a row-by-row rewrite.
    assert([a saveText:tail error:NULL] && [b loadRow:1 error:NULL] && [b saveText:head error:NULL]);
    assert([a syncWithURL:peer error:NULL]);
    uint64_t pages = total / 256;
    for (uint64_t i=0; i<32; ++i) @autoreleasepool {
        uint64_t first = 1 + ((i * 104729 + pages / 2) % pages) * 256;
        verify(a, first, first);
        NSString *original = a.text;
        NSString *changed = [@"추가한 행\n" stringByAppendingString:original];
        start = now();
        assert([a saveText:changed error:NULL]);
        measure("insert_commit", start);
        assert(a.total == total + 1);
        verify(a, first + 1, first);
        verify(a, total + 1, total);
        start = now();
        assert([a syncWithURL:peer error:NULL]);
        measure("sync_insert", start);
        verify(b, first + 1, first);
        assert(b.total == total + 1 && [b.text isEqual:changed]);
        start = now();
        assert([b saveText:original error:NULL]);
        measure("delete_commit", start);
        start = now();
        assert([b syncWithURL:local error:NULL]);
        measure("sync_delete", start);
        verify(a, first, first);
        assert(a.total == total && [a.text isEqual:original]);
    }
    [a close]; [b close];
    a = openDoc(local); b = openDoc(peer);
    assert(a.total == total && b.total == total);
    for (int i = 0; i < 1000; ++i) @autoreleasepool {
        uint64_t row = 1 + ((uint64_t)i * 104729 % pages) * 256;
        start = now();
        assert([a loadRow:row error:NULL]);
        measure("seek_after_edits", start);
        assert(a.first == row && [a.text hasPrefix:line(row)]);
    }
    verify(a, total, total);
    verify(b, total, total);
    [a close]; [b close];
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    @autoreleasepool {
        puts("operation,ms,peak_rss_bytes,footprint_bytes");
        exercise([NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]],
                 [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]]);
    }
}
