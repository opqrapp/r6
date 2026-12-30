#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <unistd.h>

static NSString *fixtureString(const uint8_t *input, size_t count) {
    return [[NSString alloc] initWithBytes:input length:count encoding:NSUTF8StringEncoding];
}

static uint64_t fixtureBytes(NSData *bytes, uint8_t *out, size_t capacity) {
    if (bytes.length && bytes.length <= capacity) memcpy(out, bytes.bytes, bytes.length);
    return bytes.length;
}

void dp_profile_pause(void) { usleep(10000); }
void dp_profile_report(const uint8_t *s, size_t n) { fprintf(stderr, "%.*s\n", (int)n, s); }

bool dp_profile_link(const uint8_t *from, size_t count, const uint8_t *to, size_t length, bool hard) {
    NSString *source = fixtureString(from, count);
    NSString *destination = fixtureString(to, length);
    NSFileManager *fm = NSFileManager.defaultManager;
    if (hard) return [fm linkItemAtPath:source toPath:destination error:nil];
    return [fm createSymbolicLinkAtPath:destination withDestinationPath:source error:nil];
}

void dp_profile_clear(const uint8_t *suite, size_t count) {
    NSString *name = fixtureString(suite, count);
    if (!name.length) return;
    [NSUserDefaults.standardUserDefaults removePersistentDomainForName:name];
}

// Require both the disposable home and its private app bundle before creating
// a fixture account. Never use the developer's installed application support.
bool dp_profile_isolated(const uint8_t *support, size_t count) {
    NSString *home = NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"];
    if (!home.isAbsolutePath || ![NSBundle.mainBundle.bundlePath hasPrefix:[home stringByAppendingString:@"/"]]) return false;
    NSString *root = [home stringByAppendingPathComponent:@"Library/Application Support"];
    return [root.stringByResolvingSymlinksInPath isEqualToString:fixtureString(support, count)];
}

uint64_t dp_profile_seed(const uint8_t *folder, size_t count, const uint8_t *token, size_t length,
                         const uint8_t *name, size_t nameSize, uint8_t *output, size_t capacity) {
    NSString *directory = fixtureString(folder, count);
    NSString *key = fixtureString(token, length);
    NSString *account = fixtureString(name, nameSize);
    NSString *bin = NSProcessInfo.processInfo.environment[@"R6_TEST_BIN_DIR"];
    if (!bin.isAbsolutePath) bin = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@".build"];
    if (!directory.isAbsolutePath || !key.length || !account.length) return 0;
    NSTask *task = [NSTask new];
    NSPipe *pipe = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:[bin stringByAppendingPathComponent:@"r6-test-fixture"]];
    task.arguments = @[@"-data", directory, @"-token", key, @"-account", account];
    task.standardOutput = pipe;
    if (![task launchAndReturnError:nil]) return 0;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFileAndReturnError:nil];
    [task waitUntilExit];
    return task.terminationStatus == 0 ? fixtureBytes(data, output, capacity) : 0;
}

#ifdef R6_BLOOD_UNIT
// Unit tests exercise the same Blood credential codec without contacting
// the user's Keychain or changing persistent defaults.
static NSMutableDictionary<NSArray *, NSData *> *fixtureAccounts(void) {
    static NSMutableDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = [NSMutableDictionary new]; });
    return table;
}

int64_t dp_account_keychain(uint64_t op, const uint8_t *service, size_t svcLength,
                            const uint8_t *user, size_t userLength, const uint8_t *label, size_t labelLength,
                            const uint8_t *input, size_t length, uint8_t *output, size_t capacity) {
    @synchronized (fixtureAccounts()) {
        if (!svcLength || !userLength) return -50;
        NSArray *key = @[fixtureString(service, svcLength), fixtureString(user, userLength)];
        NSMutableDictionary *table = fixtureAccounts();
        if (!op) return (int64_t)fixtureBytes(table[key], output, capacity);
        if (op == 1 && length && label && labelLength) table[key] = [NSData dataWithBytes:input length:length];
        else if (op == 2) [table removeObjectForKey:key];
        else return -50;
        return 0;
    }
}

uint64_t dp_account_recent(const uint8_t *name, size_t count, const uint8_t *user, size_t length,
                           bool update, uint8_t *result, size_t capacity) {
    @synchronized (fixtureAccounts()) {
        NSArray *key = @[fixtureString(name, count)];
        NSMutableDictionary *table = fixtureAccounts();
        if (!update) return fixtureBytes(table[key], result, capacity);
        if (length) table[key] = [NSData dataWithBytes:user length:length];
        else [table removeObjectForKey:key];
        return 0;
    }
}
#endif

bool dp_profile_brand(void) {
    NSURL *icon = [NSBundle.mainBundle URLForResource:@"AppIcon" withExtension:@"icns"];
    if (!icon || [NSBundle.mainBundle URLForResource:@"Logo" withExtension:@"png"]) return false;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)icon, NULL);
    if (!source) return false;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return false;
    bool ok = CGImageGetWidth(image) > 0 && CGImageGetHeight(image) > 0;
    CGImageRelease(image);
    return ok;
}

#ifdef R6_BLOOD_UNIT
extern CGImageRef dp_account_image(uint64_t key);

uint64_t dp_profile_png(uint8_t *out, size_t capacity) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, 80, 40, 8, 320, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!ctx) return 0;
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(20, 0, 40, 40));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!image) return 0;
    NSMutableData *png = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)png, (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
    if (!destination) { CGImageRelease(image); return 0; }
    CGImageDestinationAddImage(destination, image, NULL);
    CGImageRelease(image);
    bool ok = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    return ok ? fixtureBytes(png, out, capacity) : 0;
}

uint64_t dp_profile_sample(uint64_t key) {
    @synchronized (NSBundle.mainBundle) {
        CGImageRef image = dp_account_image(key);
        if (!image) return 0;
        if (CGImageGetWidth(image) != 96 || CGImageGetHeight(image) != 96 || CGImageGetBytesPerRow(image) != 384) return 1;
        CFDataRef pixels = CGDataProviderCopyData(CGImageGetDataProvider(image));
        if (!pixels) return 1;
        const uint8_t *bytes = CFDataGetBytePtr(pixels);
        bool ok = CFDataGetLength(pixels) >= 96 * 384 && !bytes[3] && bytes[48 * 384 + 4 * 10 + 3] == 255;
        CFRelease(pixels);
        return ok ? 2 : 1;
    }
}
#endif
