#import <Foundation/Foundation.h>

// NSString and NSData stay on this side of the host boundary. Blood maps
// session handles to stored identifiers before writing preferences.
static NSString *preferenceString(const uint8_t *bytes, size_t count) {
    return [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
}

static NSUserDefaults *preferences(const uint8_t *bytes, size_t count) {
    return count ? [[NSUserDefaults alloc] initWithSuiteName:preferenceString(bytes, count)]
                 : NSUserDefaults.standardUserDefaults;
}

uint64_t dp_pref_read(const uint8_t *suite, size_t ns, const uint8_t *name, size_t n,
                      uint8_t *output, size_t size) {
    id item = [preferences(suite, ns) objectForKey:preferenceString(name, n)];
    if (!item) return 0;
    NSData *data = [item isKindOfClass:NSData.class] ? item :
        [NSJSONSerialization dataWithJSONObject:item options:NSJSONWritingFragmentsAllowed error:nil];
    if (data.length && data.length <= size) memcpy(output, data.bytes, data.length);
    return data.length;
}

bool dp_pref_save(const uint8_t *suite, size_t ns, const uint8_t *name, size_t n,
                  const uint8_t *bytes, size_t count, bool raw) {
    NSString *key = preferenceString(name, n);
    NSUserDefaults *defaults = preferences(suite, ns);
    if (!key.length || !defaults) return false;
    if (!count) {
        [defaults removeObjectForKey:key];
        return true;
    }
    NSData *data = [NSData dataWithBytes:bytes length:count];
    id value = raw ? data : [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil];
    if (!value || ![NSPropertyListSerialization propertyList:value isValidForFormat:NSPropertyListBinaryFormat_v1_0])
        return false;
    [defaults setObject:value forKey:key];
    return true;
}

int64_t dp_compare_names(const uint8_t *a, size_t n, const uint8_t *b, size_t m) {
    return [preferenceString(a, n) localizedStandardCompare:preferenceString(b, m)];
}
