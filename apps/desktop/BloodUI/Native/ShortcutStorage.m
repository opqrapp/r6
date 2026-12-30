#import <Foundation/Foundation.h>

// Only this process shares a revision. Every app bundle keeps its own defaults.
// The example and unbundled / native checks use an in-memory copy.
static NSData *cached;
static uint64_t revision = 1;
static NSString *const storage = @"r6.blood.commandBindings.v1";

static NSUserDefaults *settings(void) {
#if defined(R6_NATIVE_CHECKS) || defined(R6_BLOOD_TESTS)
    return nil;
#else
    if (!NSBundle.mainBundle.bundleIdentifier.length) return nil;
#ifndef R6_RELEASE
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--blood-find-example"]) return nil;
#endif
    return NSUserDefaults.standardUserDefaults;
#endif
}

bool dp_shortcut_sync(void) {
#if defined(R6_BLOOD_TESTS) || defined(R6_NATIVE_CHECKS)
    return false;
#else
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSString *prefix = @"com.opqrapp.r6.dev.";
    if (!bundle.length) return false;
    if (![bundle hasPrefix:prefix]) return true;
    return ![[NSUUID alloc] initWithUUIDString:[bundle substringFromIndex:prefix.length]];
#endif
}

uint64_t dp_shortcut_revision(void) { return revision; }

static NSData *readSettings(void) {
    NSUserDefaults *defaults = settings();
    NSData *source = [defaults dataForKey:storage] ?: [defaults dataForKey:@"r6.commandBindings.v3"]
        ?: [defaults dataForKey:@"r6.commandBindings.v2"] ?: [defaults dataForKey:@"r6.commandBindings.v1"];
    if (!source) return NSData.data;
    NSData *bad = [@"null" dataUsingEncoding:NSUTF8StringEncoding];
    if (!source.length || source.length > 256 * 1024) return bad;
    id value;
    if (source.length >= 6 && !memcmp(source.bytes, "bplist", 6)) {
        value = [NSPropertyListSerialization propertyListWithData:source options:0 format:NULL error:NULL];
    } else {
        value = [NSJSONSerialization JSONObjectWithData:source options:NSJSONReadingJSON5Allowed error:NULL];
        if ([value isKindOfClass:NSDictionary.class]) return source.length <= 64 * 1024 ? source : bad;
    }
    if (![value isKindOfClass:NSArray.class] || ![NSJSONSerialization isValidJSONObject:value]) return bad;
    return [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] ?: bad;
}

uint64_t dp_shortcut_read(uint8_t *out, size_t capacity) {
    if (!cached) cached = readSettings();
    if (capacity >= cached.length && cached.length) memcpy(out, cached.bytes, cached.length);
    return cached.length;
}

static NSData *encodeSettings(NSData *data) {
    id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![value isKindOfClass:NSArray.class]) return nil;
    NSData *archive = [NSPropertyListSerialization dataWithPropertyList:value
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return archive.length && archive.length <= 256 * 1024 ? archive : nil;
}

bool dp_shortcut_fits(const uint8_t *bytes, size_t length) {
    return encodeSettings([NSData dataWithBytes:bytes length:length]) != nil;
}

uint64_t dp_shortcut_save(uint64_t expected, const uint8_t *bytes, size_t length) {
    if (expected != revision || revision == UINT64_MAX) return 0;
    NSData *data = [NSData dataWithBytes:bytes length:length];
    NSData *archive = encodeSettings(data);
    if (!archive) return 0;
    [settings() setObject:archive forKey:storage];
    cached = data;
    return ++revision;
}

static NSString *text(const uint8_t *bytes, size_t length) {
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

uint64_t dp_shortcut_compare(const uint8_t *a, size_t n, const uint8_t *b, size_t m) {
    return (uint64_t)(1 + [text(a,n) localizedStandardCompare:text(b,m)]);
}

// Blood checks syntax limits and chooses the input. Keep ICU semantics shared
// with existing macOS rules, including Unicode sets and case-insensitive flags.
uint64_t dp_shortcut_regex(const uint8_t *pattern, size_t length, bool insensitive,
                           const uint8_t *value, size_t count) {
    static NSCache<NSString *, NSRegularExpression *> *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns = [NSCache new];
        patterns.countLimit = 512;
    });
    NSString *source = text(pattern, length);
    NSString *key = [(insensitive ? @"i" : @"s") stringByAppendingString:source];
    NSRegularExpression *regex = [patterns objectForKey:key];
    if (!regex) {
        regex = [NSRegularExpression regularExpressionWithPattern:source
            options:insensitive ? NSRegularExpressionCaseInsensitive : 0 error:NULL];
        if (!regex) return 0;
        [patterns setObject:regex forKey:key];
    }
    NSString *target = text(value, count);
    return [regex firstMatchInString:target options:0 range:NSMakeRange(0, target.length)] ? 2 : 1;
}
