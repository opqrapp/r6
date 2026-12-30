#import <Foundation/Foundation.h>

// Blood owns channel and origin selection. The host supplies only bundle
// strings and the per-bundle preference, with a separate suite for checks.
static NSString *const serverKey = @"r6.syncServer";

static NSUserDefaults *channelDefaults(const uint8_t *bytes, size_t count) {
    if (!count) return NSUserDefaults.standardUserDefaults;
    NSString *suite = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    if (!suite.length) return nil;
    return [[NSUserDefaults alloc] initWithSuiteName:suite];
}

uint64_t dp_channel_read(uint64_t field, const uint8_t *suite, size_t count, uint8_t *out, size_t capacity) {
    NSString *value;
    switch (field) {
        case 0: value = NSBundle.mainBundle.bundleIdentifier; break;
        case 1: value = [NSBundle.mainBundle objectForInfoDictionaryKey:@"R6ProductName"] ?: @"스페이서"; break;
        case 2: value = [channelDefaults(suite, count) stringForKey:serverKey]; break;
        case 4: value = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"]; break;
        case 3: {
            NSArray *types = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleURLTypes"];
            NSArray *schemes = [types.firstObject objectForKey:@"CFBundleURLSchemes"];
            value = schemes.firstObject ?: @"r6-dev";
            break;
        }
        default: return UINT64_MAX;
    }
    if (![value isKindOfClass:NSString.class]) return 0;
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > capacity) return UINT64_MAX;
    if (data.length) memcpy(out, data.bytes, data.length);
    return data.length;
}

bool dp_channel_save(const uint8_t *suite, size_t count, const uint8_t *bytes, size_t length) {
    NSUserDefaults *defaults = channelDefaults(suite, count);
    NSString *value = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (!defaults || !value.length) return false;
    [defaults setObject:value forKey:serverKey];
    // The relaunched app must see the preference immediately.
    return [defaults synchronize] && [[defaults stringForKey:serverKey] isEqualToString:value];
}
