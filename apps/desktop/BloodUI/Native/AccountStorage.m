#import "Services.h"
#import <AppKit/AppKit.h>
#import <Security/Security.h>

bool R6LoginRandom(uint8_t *output, size_t count) {
    return count == 64 && SecRandomCopyBytes(kSecRandomDefault, count, output) == errSecSuccess;
}

bool R6LoginOpen(NSURL *url) {
    return [NSWorkspace.sharedWorkspace openURL:url];
}

static NSDictionary *item(NSString *service, NSString *account) {
    return @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: service,
              (__bridge id)kSecAttrAccount: account };
}

NSData *R6LoginRead(NSString *service, NSString *account, int32_t *status) {
    NSMutableDictionary *query = [item(service, account) mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    *status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    id data = CFBridgingRelease(result);
    if (*status == errSecItemNotFound) {
        *status = errSecSuccess;
        return nil;
    }
    if (*status != errSecSuccess) return nil;
    return [data isKindOfClass:NSData.class] ? data : [NSData data];
}

int32_t R6LoginSave(NSString *service, NSString *account, NSString *label, NSData *data) {
    NSDictionary *identity = item(service, account);
    NSMutableDictionary *query = [identity mutableCopy];
    query[(__bridge id)kSecAttrLabel] = label;
    query[(__bridge id)kSecValueData] = data;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    if (status != errSecDuplicateItem) return status;
    NSDictionary *changes = @{ (__bridge id)kSecValueData: data };
    return SecItemUpdate((__bridge CFDictionaryRef)identity, (__bridge CFDictionaryRef)changes);
}

int32_t R6LoginRemove(NSString *service, NSString *account) {
    OSStatus status = SecItemDelete((__bridge CFDictionaryRef)item(service, account));
    return status == errSecItemNotFound ? errSecSuccess : status;
}
