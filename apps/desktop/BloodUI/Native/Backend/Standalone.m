#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import "Services.h"
#include <stdlib.h>

#import "StoreCodes.h"
#import "StoreArguments.h"
extern uint64_t dp_result(uint8_t *, size_t);
extern CGImageRef dp_account_image(uint64_t key);

bool dp_signin_available(void) { return dp_account_image(UINT64_MAX) != NULL; }

#ifdef R6_DESKTOP_BACKEND
static NSData *copyResult(void) {
    uint64_t size = dp_result(NULL, 0);
    if (size > (64UL << 20)) return nil;
    NSMutableData *bytes = [NSMutableData dataWithLength:size];
    return dp_result(bytes.mutableBytes, size) == size ? bytes : nil;
}

uint64_t dp_open_file(const void *object) {
    NSURL *url = (__bridge NSURL *)object;
    if (url && !url.isFileURL) return 0;
    NSData *name = [url.path dataUsingEncoding:NSUTF8StringEncoding];
    if (!dp_service(HGStoreOpenOutline, 0, 0, name.bytes, name.length)) return 0;
    NSData *number = copyResult();
    NSString *key = [[NSString alloc] initWithData:number encoding:NSUTF8StringEncoding];
    return key.length ? strtoull(key.UTF8String, NULL, 10) : 0;
}

void dp_close_file(uint64_t id) { dp_service(HGStoreCloseOutline, id, 0, NULL, 0); }

uint64_t dp_file_editor(uint64_t key) {
    if (!dp_service(HGStoreOutlineName, key, 0, NULL, 0)) return 0;
    NSData *name = copyResult();
    if (!name || !dp_service(HGStoreOutlineData, key, 0, NULL, 0)) return 0;
    NSData *file = copyResult();
    if (!file || blood_thread_enter() != 0) return 0;
    return hg_file_open(key, name.bytes, name.length, file.bytes, file.length);
}

bool dp_outline_path(const uint8_t *path, size_t length) {
    return dp_service(HGStoreCheckPath, HGPathOutline, 0, path, length) == 1;
}
#endif
