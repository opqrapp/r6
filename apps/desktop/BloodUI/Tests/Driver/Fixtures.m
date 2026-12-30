#import <Foundation/Foundation.h>
#import "outline.h"
#import <assert.h>

extern uint64_t dp_backend_handle(void);
static NSArray<NSString *> *resources;

void test_cleanup(void) {
    if (!resources) return;
    [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:resources[0]];
    [NSFileManager.defaultManager removeItemAtPath:resources[1] error:nil];
    resources = nil;
}

uint64_t test_init(void) {
    if (resources || NSBundle.mainBundle.bundleIdentifier || !r6_test_init(dp_backend_handle())) return 0;
    uint8_t output[4096];
    size_t n = r6_test_resources(dp_backend_handle(), output, sizeof(output));
    assert(n && n <= sizeof(output));
    resources = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:output length:n] options:0 error:nil];
    assert(resources.count == 2 && [resources[0] hasPrefix:@"r6.desktop-tests."]);
    assert([[NSUUID alloc] initWithUUIDString:resources[1].lastPathComponent]);
    return 1;
}

bool test_workspace_account(uint64_t count) { return r6_test_account(dp_backend_handle(), count); }
bool test_open_outline(uint64_t id, const uint8_t *p, size_t n) { return r6_test_outline(dp_backend_handle(), id, p, n); }
bool test_saved_autosave(uint64_t id) { return r6_test_saved(dp_backend_handle(), id); }

uint64_t test_viewport_fixture(NSInteger scenario) {
    return r6_test_document(dp_backend_handle(), (uint64_t)scenario, true);
}
uint64_t benchmark_document(int32_t index) {
    return r6_test_document(dp_backend_handle(), (uint64_t)index, false);
}
uint64_t benchmark_explorer(uint64_t *child) { return r6_test_explorer(dp_backend_handle(), child, 1); }
