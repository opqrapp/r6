#if !defined(R6_BLOOD_DEMO) || defined(R6_RELEASE) || defined(R6_BLOOD_TESTS)
#error Worktree demos must only be linked into an isolated demo executable.
#endif

#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>

static NSString *stringFrom(const uint8_t *bytes, size_t size) {
    return [[NSString alloc] initWithBytes:bytes length:size encoding:NSUTF8StringEncoding];
}

uint64_t dp_demo_seed(const uint8_t *path, size_t count, const uint8_t *token, size_t length,
                      const uint8_t *account, size_t size, uint8_t *output, size_t capacity) {
    @autoreleasepool {
        NSString *folder = stringFrom(path, count);
        NSString *key = stringFrom(token, length);
        NSString *name = stringFrom(account, size);
        if (!folder.length || !key.length || !name.length || NSThread.isMainThread) return 0;
        NSTask *tool = [NSTask new];
        NSPipe *pipe = [NSPipe pipe];
        tool.executableURL = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/r6-test-fixture"];
        tool.arguments = @[@"-data", folder, @"-token", key, @"-account", name];
        tool.standardOutput = pipe;
        if (![tool launchAndReturnError:nil]) return 0;
        NSData *data = [pipe.fileHandleForReading readDataToEndOfFileAndReturnError:nil];
        [tool waitUntilExit];
        if (tool.terminationStatus != 0 || !data.length || data.length > capacity) return 0;
        memcpy(output, data.bytes, data.length);
        return data.length;
    }
}

static void quoteLine(CGContextRef pdf, NSString *text, CGFloat y, CGFloat size, bool bold) {
    CTFontRef font = CTFontCreateWithName(bold ? CFSTR("AppleSDGothicNeo-Bold") : CFSTR("AppleSDGothicNeo-Regular"),
                                          size, NULL);
    NSDictionary *style = @{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font};
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:style];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    CGContextSetTextPosition(pdf, 42, y);
    CTLineDraw(line, pdf);
    CFRelease(line);
    CFRelease(font);
}

uint64_t dp_demo_quote(uint8_t *output, size_t capacity) {
    @autoreleasepool {
        CGRect page = CGRectMake(0, 0, 520, 520);
        NSMutableData *data = [NSMutableData data];
        CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)data);
        if (!consumer) return 0;
        CGContextRef pdf = CGPDFContextCreate(consumer, &page, NULL);
        CGDataConsumerRelease(consumer);
        if (!pdf) return 0;
        CGPDFContextBeginPage(pdf, NULL);
        quoteLine(pdf, @"봄 컬렉션 촬영 견적", 434, 26, true);
        quoteLine(pdf, @"바다 스튜디오   /   샘플 문서", 403, 13, false);
        quoteLine(pdf, @"기본 패키지                     450,000원", 308, 17, false);
        quoteLine(pdf, @"추가 촬영                        150,000원", 266, 17, false);
        CGContextSetRGBStrokeColor(pdf, 0.15, 0.4, 0.65, 1);
        const CGPoint line[] = {{42,230}, {478,230}};
        CGContextStrokeLineSegments(pdf, line, 2);
        quoteLine(pdf, @"합계     600,000원", 181, 21, true);
        CGPDFContextEndPage(pdf);
        CGPDFContextClose(pdf);
        CGContextRelease(pdf);
        if (!data.length || data.length > capacity) return 0;
        memcpy(output, data.bytes, data.length);
        return data.length;
    }
}
