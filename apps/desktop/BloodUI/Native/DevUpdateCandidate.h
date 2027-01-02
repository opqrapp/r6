#import "DevUpdateSignature.h"

static const NSUInteger HGPreviewLimit = 1024 * 1024;
static const NSUInteger HGPreviewArchiveLimit = 128 * 1024 * 1024;
static NSString *const HGPreviewNamespace = @"http://www.andymatuschak.org/xml-namespaces/sparkle";

static NSString *HGPreviewField(NSXMLElement *element, NSString *name) {
    NSArray *values = [element elementsForLocalName:name URI:HGPreviewNamespace];
    return values.count == 1 ? [values.firstObject stringValue] : nil;
}

static BOOL HGPreviewMatches(NSString *value, NSString *pattern) {
    return value.length && [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

// Match script/desktop/package.py. Keep the URL, size and signature together even
// when a publisher replaces the asset without changing the visible version.
static NSDictionary *HGPreviewFeedItem(NSXMLElement *item) {
    NSString *build = HGPreviewField(item, @"version");
    NSString *number = HGPreviewField(item, @"shortVersionString");
    if (!HGPreviewMatches(build, @"\\A[1-9][0-9]{0,17}\\z") ||
        !HGPreviewMatches(number, @"\\A(0|[1-9][0-9]{0,4})(\\.(0|[1-9][0-9]{0,4})){2}\\z")) return nil;
    NSArray *enclosures = [item elementsForName:@"enclosure"];
    if (enclosures.count != 1) return nil;
    NSXMLElement *zip = enclosures.firstObject;
    NSString *address = [zip attributeForName:@"url"].stringValue;
    NSString *length = [zip attributeForName:@"length"].stringValue;
    NSString *signature = [zip attributeForLocalName:@"edSignature" URI:HGPreviewNamespace].stringValue;
    if (!HGPreviewMatches(length, @"\\A[1-9][0-9]{0,8}\\z") || (NSUInteger)length.integerValue > HGPreviewArchiveLimit ||
        signature.length != 88 || [[NSData alloc] initWithBase64EncodedString:signature options:0].length != 64) return nil;
    NSString *prefix = [NSString stringWithFormat:@"https://github.com/opqrapp/r6/releases/download/desktop-v%@-beta.", number];
    if (![address hasPrefix:prefix]) return nil;
    NSArray *parts = [[address substringFromIndex:prefix.length] componentsSeparatedByString:@"/"];
    if (parts.count != 2 || !HGPreviewMatches(parts[0], @"\\A[1-9][0-9]{0,17}\\z")) return nil;
    NSString *filename = [NSString stringWithFormat:@"r6-%@-beta.%@-macos-arm64.zip", number, parts[0]];
    if (![filename isEqualToString:parts[1]]) return nil;
    NSString *fileID = [NSString stringWithFormat:@"%@:%@:%@", signature, length, address];
    return @{@"version":@{@"number":number, @"build":build, @"channel":@"beta", @"file_id":fileID},
             @"url":address, @"length":@(length.integerValue), @"signature":signature};
}

// nil means an invalid feed. An empty dictionary means no beta is published.
static NSDictionary *HGPreviewCandidate(NSData *data) {
    if (!data.length || data.length > HGPreviewLimit || !HGVerifyPreviewFeed(data)) return nil;
    NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!xml || [xml containsString:@"<!DOCTYPE"] || [xml containsString:@"\0"]) return nil;
    NSError *error = nil;
    NSXMLDocument *document = [[NSXMLDocument alloc] initWithXMLString:xml
        options:NSXMLNodeLoadExternalEntitiesNever error:&error];
    if (error || ![document.rootElement.name isEqualToString:@"rss"]) return nil;
    NSArray *channels = [document.rootElement elementsForName:@"channel"];
    if (channels.count != 1) return nil;
    NSXMLElement *channel = channels.firstObject;
    if (![HGPreviewField(channel, @"bundleIdentifier") isEqualToString:@"com.opqrapp.r6.prod"]) return nil;
    NSDictionary *candidate = @{};
    for (NSXMLElement *item in [channel elementsForName:@"item"]) {
        if (![HGPreviewField(item, @"channel") isEqualToString:@"beta"]) continue;
        NSDictionary *entry = HGPreviewFeedItem(item);
        if (!entry) return nil;
        long long build = [entry[@"version"][@"build"] longLongValue];
        long long highest = [candidate[@"version"][@"build"] longLongValue];
        if (build == highest && ![entry isEqual:candidate]) return nil;
        if (build > highest) candidate = entry;
    }
    return candidate;
}
