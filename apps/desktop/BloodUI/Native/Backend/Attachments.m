#ifdef R6_DESKTOP_BACKEND
#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "StoreCodes.h"
#import "StoreArguments.h"
extern uint64_t dp_result(uint8_t *, size_t);
extern void dp_image_register(uint64_t, NSData *);

static NSData *resultBytes(void) {
    uint64_t length = dp_result(NULL, 0);
    if (length > 1 << 20) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:length];
    return dp_result(data.mutableBytes, data.length) == length ? data : nil;
}

static NSString *resultText(void) {
    return [[NSString alloc] initWithData:resultBytes() encoding:NSUTF8StringEncoding];
}

void *dp_file_choice(uint64_t target) {
    if (!dp_service(HGStoreCaptureFile, target, 0, NULL, 0)) return NULL;
    NSData *data = resultBytes();
    return data ? (__bridge_retained void *)data : NULL;
}

bool dp_check_file_choice(const void *choice) {
    NSData *data = (__bridge NSData *)choice;
    return data.length && dp_service(HGStoreValidateFile, 0, 0, data.bytes, data.length);
}

void *dp_finish_preview(const void *file, const void *destination) {
    NSURL *source = (__bridge NSURL *)file;
    NSURL *target = (__bridge NSURL *)destination;
    if (!source.isFileURL) return NULL;
    NSArray *pair = @[source.path, target.isFileURL ? target.path : @""];
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:pair options:0 error:nil];
    if (bytes && dp_service(HGStoreExportAttachment, 0, 0, bytes.bytes, bytes.length)) return NULL;
    NSString *message = bytes ? resultText() : nil;
    NSError *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
                                      userInfo:@{NSLocalizedDescriptionKey: message ?: @"첨부를 저장할 수 없습니다."}];
    return (__bridge_retained void *)error;
}

typedef void (^PictureReply)(uint64_t, NSString *);

// Main-thread callbacks own the native bytes. The worker receives an opaque
// number and copies them while the operation is still live.
static NSMutableDictionary<NSNumber *, NSNumber *> *pastes(void) {
    static NSMutableDictionary *table;
    if (!table) table = [NSMutableDictionary new];
    return table;
}

void dp_cancel_image_paste(uint64_t ticket) {
    NSNumber *input = pastes()[@(ticket)];
    if (!input) return;
    [pastes() removeObjectForKey:@(ticket)];
    dp_service(HGStoreCancelPicture, ticket, 0, NULL, 0);
    dp_image_register(input.unsignedLongLongValue, nil);
}

static void pollPaste(uint64_t ticket, PictureReply reply) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (!pastes()[@(ticket)]) return;
        bool ok = dp_service(HGStorePollPicture, ticket, 0, NULL, 0);
        NSString *message = resultText();
        if (ok && message && !message.length) { pollPaste(ticket, reply); return; }
        reply(ticket, ok ? nil : (message ?: @"이미지를 읽을 수 없습니다."));
        // The view consumes its token synchronously or discards the paste.
        dp_cancel_image_paste(ticket);
    });
}

uint64_t dp_begin_image_paste(uint64_t document, const void *object, const void *identifier, PictureReply reply) {
    NSData *data = (__bridge NSData *)object;
    NSString *name = (__bridge NSString *)identifier;
    HGPictureKind kind = [name isEqualToString:UTTypePNG.identifier] ? HGPicturePNG :
                         [name isEqualToString:UTTypeJPEG.identifier] ? HGPictureJPEG :
                         [name isEqualToString:UTTypeTIFF.identifier] ? HGPictureTIFF : HGPictureUnknown;
    if (kind == HGPictureUnknown || !data.length || data.length > 128 << 20 || !reply) return 0;
    static uint64_t next;
    uint64_t key = ++next;
    dp_image_register(key, data);
    NSData *value = [@(key).stringValue dataUsingEncoding:NSUTF8StringEncoding];
    uint64_t ticket = dp_service(HGStoreBeginPicture, document, kind, value.bytes, value.length) ? resultText().longLongValue : 0;
    if (!ticket) { dp_image_register(key, nil); return 0; }
    pastes()[@(ticket)] = @(key);
    pollPaste(ticket, reply);
    return ticket;
}
#endif
