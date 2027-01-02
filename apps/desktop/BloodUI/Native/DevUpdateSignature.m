#if defined(R6_DEV_UPDATE_PREVIEW)
#import "DevUpdateSignature.h"
#import "outline.h"

static BOOL verifyBytes(NSData *data, NSUInteger length, NSString *encoded) {
    if (!length || length > data.length || encoded.length != 88) return NO;
    NSData *signature = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    if (signature.length != 64) return NO;
    return hg_verify_preview_signature(data.bytes, length, signature.bytes, signature.length) &&
           blood_last_trap_code() == 0;
}

BOOL HGVerifyPreviewFeed(NSData *rawXML) {
    // Sparkle signs the raw XML before its final comment. No unsigned suffix may reach the parser.
    NSData *marker = [@"<!-- sparkle-signatures:" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange start = [rawXML rangeOfData:marker options:0 range:NSMakeRange(0, rawXML.length)];
    if (start.location == NSNotFound || !start.location || rawXML.length - start.location > 192) return NO;
    NSData *footer = [rawXML subdataWithRange:NSMakeRange(start.location, rawXML.length - start.location)];
    NSString *text = [[NSString alloc] initWithData:footer encoding:NSASCIIStringEncoding];
    if (!text) return NO;
    NSString *format = @"\\A<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/]{86}==)\nlength: ([1-9][0-9]{0,8})\n-->\n?\\z";
    NSRegularExpression *pattern = [NSRegularExpression regularExpressionWithPattern:format options:0 error:NULL];
    NSTextCheckingResult *match = [pattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match || [text substringWithRange:[match rangeAtIndex:2]].integerValue != (NSInteger)start.location) return NO;
    return verifyBytes(rawXML, start.location, [text substringWithRange:[match rangeAtIndex:1]]);
}

BOOL HGVerifyPreviewArchive(NSURL *file, NSString *signatureBase64) {
    if (!file.isFileURL) return NO;
    NSData *bytes = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:NULL];
    if (!bytes.length || blood_thread_enter() != 0) return NO;
    BOOL valid = verifyBytes(bytes, bytes.length, signatureBase64);
    blood_thread_leave();
    return valid;
}
#endif
