#import "Services.h"

// Keep the Keychain item format, service and username identical across app
// versions. Missing and unreadable items are distinct results.
static NSString *stringValue(const uint8_t *bytes, size_t count) {
    return [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
}

#ifndef R6_BLOOD_UNIT
int64_t dp_account_keychain(uint64_t op, const uint8_t *service, size_t svcLength,
                            const uint8_t *user, size_t userLength, const uint8_t *label, size_t labelLength,
                            const uint8_t *input, size_t length, uint8_t *output, size_t capacity) {
    @autoreleasepool {
        NSString *key = stringValue(service, svcLength);
        NSString *account = stringValue(user, userLength);
        if (!key.length || !account.length) return -50;
        if (op == 0) {
            int32_t status = 0;
            NSData *value = R6LoginRead(key, account, &status);
            if (status != 0) return status;
            if (!value) return 0;
            if (!value.length || value.length > capacity) return (int64_t)capacity + 1;
            memcpy(output, value.bytes, value.length);
            return (int64_t)value.length;
        }
        if (op == 1 && length && labelLength) {
            NSData *value = [NSData dataWithBytes:input length:length];
            return R6LoginSave(key, account, stringValue(label, labelLength), value);
        }
        return op == 2 ? R6LoginRemove(key, account) : -50;
    }
}

uint64_t dp_account_recent(const uint8_t *key, size_t count, const uint8_t *user, size_t length,
                           bool update, uint8_t *result, size_t capacity) {
    @autoreleasepool {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSString *setting = stringValue(key, count);
        if (!setting.length) return 0;
        if (update) {
            if (length) [defaults setObject:stringValue(user, length) forKey:setting];
            else [defaults removeObjectForKey:setting];
            return 0;
        }
        NSData *value = [[defaults stringForKey:setting] dataUsingEncoding:NSUTF8StringEncoding];
        if (value.length > capacity) return 0;
        if (value.length) memcpy(result, value.bytes, value.length);
        return value.length;
    }
}

#endif

double dp_account_now(void) {
    return NSDate.timeIntervalSinceReferenceDate + NSTimeIntervalSince1970;
}

// Authentication runs on a worker. Network.framework and browser operations
// remain serialized on the main queue. Cancellation also comes from that queue.
static R6LoginListener *current;

void dp_account_cancel(void) {
    NSCAssert(NSThread.isMainThread, @"Login cancellation belongs on the main thread");
    [current close];
    current = nil;
}

uint64_t dp_account_listener(const uint8_t *state, size_t count) {
    if (NSThread.isMainThread) return 0;
    NSString *nonce = stringValue(state, count);
    NSString *product = [NSBundle.mainBundle objectForInfoDictionaryKey:@"R6ProductName"] ?: @"스페이서";
    __block R6LoginListener *listener;
    dispatch_sync(dispatch_get_main_queue(), ^{
        dp_account_cancel();
        listener = [[R6LoginListener alloc] initWithState:nonce product:product];
        current = listener;
    });
    return (uint64_t)CFBridgingRetain(listener);
}

void dp_account_close(uint64_t handle) {
    R6LoginListener *listener = CFBridgingRelease((CFTypeRef)handle);
    dispatch_sync(dispatch_get_main_queue(), ^{
        [listener close];
        if (listener == current) current = nil;
    });
}

int64_t dp_account_callback(uint64_t handle, const uint8_t *url, size_t size, double seconds,
                            uint8_t *out, size_t capacity) {
    @autoreleasepool {
        if (NSThread.isMainThread || !handle || seconds <= 0 || seconds > 600) return -5;
        R6LoginListener *listener = (__bridge R6LoginListener *)(void *)handle;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSData *bytes;
        __block int64_t status = -4;
        R6LoginReply reply = ^(NSString *value, uint64_t code) {
            status = -(int64_t)code;
            if (code == 1) bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
            dispatch_semaphore_signal(done);
        };
        NSString *address = stringValue(url, size);
        dispatch_sync(dispatch_get_main_queue(), ^{
            if (listener != current) { reply(nil, 2); return; }
            if (!size) { [listener start:reply]; return; }
            NSURL *browser = [NSURL URLWithString:address encodingInvalidCharacters:NO];
            if (!browser || !R6LoginOpen(browser)) { reply(nil, 4); return; }
            [listener receive:reply];
        });
        dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC));
        if (dispatch_semaphore_wait(done, deadline) != 0) {
            dispatch_sync(dispatch_get_main_queue(), ^{ [listener timeout]; });
            return -5;
        }
        if (!bytes.length) return status;
        if (bytes.length > capacity) return -4;
        memcpy(out, bytes.bytes, bytes.length);
        return (int64_t)bytes.length;
    }
}

bool dp_account_random(uint8_t *bytes, size_t count) {
    return R6LoginRandom(bytes, count);
}

uint64_t dp_account_badge(const uint8_t *key, size_t size, const uint8_t *value, size_t length,
                          uint8_t *out, size_t capacity) {
    @autoreleasepool {
        NSString *setting = stringValue(key, size);
        if (!setting.length) return 0;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        if (length) {
            [defaults setObject:@{@"name":stringValue(value, length)} forKey:setting];
            [NSNotificationCenter.defaultCenter postNotificationName:@"r6.accountBadgeChanged" object:nil];
            return 0;
        }
        id name = [defaults dictionaryForKey:setting][@"name"];
        if (![name isKindOfClass:NSString.class]) return 0;
        NSData *bytes = [name dataUsingEncoding:NSUTF8StringEncoding];
        if (bytes.length && bytes.length <= capacity) memcpy(out, bytes.bytes, bytes.length);
        return bytes.length;
    }
}

uint64_t dp_account_nfc(const uint8_t *input, size_t length, uint8_t *out, size_t capacity) {
    @autoreleasepool {
        NSString *text = stringValue(input, length);
        NSString *canonical = [text stringByApplyingTransform:@"NFC" reverse:NO];
        NSData *bytes = [canonical dataUsingEncoding:NSUTF8StringEncoding];
        if (bytes.length && bytes.length <= capacity) memcpy(out, bytes.bytes, bytes.length);
        return bytes.length;
    }
}

int64_t dp_account_local_date(const uint8_t *input, size_t length) {
    @autoreleasepool {
        NSString *text = stringValue(input, length);
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm";
        NSDate *date = [formatter dateFromString:text];
        if (!date || ![[formatter stringFromDate:date] isEqualToString:text]) return 0;
        return (int64_t)date.timeIntervalSince1970;
    }
}

// Calendar boundaries are local. A day can span 23 or 25 hours.
bool dp_account_calendar(int64_t seconds, int64_t now, int64_t *out, size_t count) {
    if (count != 5 || !out) return false;
    @autoreleasepool {
        NSCalendar *calendar = NSCalendar.currentCalendar;
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(double)seconds];
        NSDate *today = [NSDate dateWithTimeIntervalSince1970:(double)now];
        NSDateComponents *parts = [calendar components:NSCalendarUnitMonth | NSCalendarUnitDay |
                                   NSCalendarUnitHour | NSCalendarUnitMinute fromDate:date];
        out[0] = [calendar components:NSCalendarUnitDay fromDate:[calendar startOfDayForDate:date]
                              toDate:[calendar startOfDayForDate:today] options:0].day;
        out[1] = parts.month;
        out[2] = parts.day;
        out[3] = parts.hour;
        out[4] = parts.minute;
        return true;
    }
}

uint64_t dp_account_deadline(int64_t seconds, uint8_t *out, size_t capacity) {
    @autoreleasepool {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(double)seconds];
        NSString *local = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle
                                                         timeStyle:NSDateFormatterShortStyle];
        NSData *bytes = [local dataUsingEncoding:NSUTF8StringEncoding];
        if (bytes.length && bytes.length <= capacity) memcpy(out, bytes.bytes, bytes.length);
        return bytes.length;
    }
}

#ifndef R6_BLOOD_UNIT
bool dp_invitation_link(const void *object) {
    NSURL *url = (__bridge NSURL *)object;
    NSData *text = [url.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
    if (!text.length || blood_thread_enter() != 0) return false;
    bool accepts = r6_invitation_link(text.bytes, text.length);
    return !blood_last_trap_code() && accepts;
}
#endif
