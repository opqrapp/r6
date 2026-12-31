#import "LocalLinksStore.h"
#import <assert.h>

static NSString *reference(void) {
    return [@"dotbeam-local:" stringByAppendingString:NSUUID.UUID.UUIDString.lowercaseString];
}

void testLocalLinks(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *first = [manager.temporaryDirectory.URLByResolvingSymlinksInPath URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSURL *second = [manager.temporaryDirectory.URLByResolvingSymlinksInPath URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    HGSetTestLocalLinkDirectory(first);
    NSString *app = reference(), *html = reference(), *newKey = reference();
    NSURL *program = [NSURL URLWithString:@"file:///Users/test/dotbeam%20Dev.app"];
    NSURL *page = [NSURL fileURLWithPath:@"/Users/test/한글 %20.html" isDirectory:NO];
    NSURL *target = nil;
    assert(HGSaveLocalLinks(@{}));
    assert(HGReadLocalLink(app, &target) && !target);
    assert(HGSaveLocalLinks((@{app:program, html:page})));
    assert(HGReadLocalLink(app, &target) && [target.path isEqual:@"/Users/test/dotbeam Dev.app"]);
    assert(HGReadLocalLink(html, &target) && [target.path isEqual:page.path]);

    assert(!HGSaveLocalLinks((@{newKey:page, app:page})));
    assert(HGReadLocalLink(newKey, &target) && !target);
    assert(HGReadLocalLink(app, &target) && [target isEqual:program]);
    assert(!HGReadLocalLink(app.uppercaseString, &target) && !target);
    assert(!HGReadLocalLink(@"dotbeam-local:../../folder", &target));
    for (NSString *bad in @[@"https://example.org", @"file://other/Users/test", @"file:///tmp/../test",
                            @"file:///tmp/%0Aapp", @"file:///tmp/app#name", @"file:///tmp/app?secret"]) {
        assert(!HGSaveLocalLinks(@{newKey:[NSURL URLWithString:bad]}));
    }

    HGSetTestLocalLinkDirectory(second);
    assert(HGReadLocalLink(app, &target) && !target);
    assert(HGReconnectLocalLink(app, nil, page));
    assert(!HGReconnectLocalLink(app, nil, program));
    assert(!HGReconnectLocalLink(app, program, program));
    assert(HGReadLocalLink(app, &target) && [target isEqual:page]);
    assert(HGReconnectLocalLink(app, page, program));
    assert(HGReadLocalLink(app, &target) && [target isEqual:program]);
    assert(HGReadLocalLink(html, &target) && !target);

    HGSetTestLocalLinkDirectory([first URLByAppendingPathComponent:@"LocalLinks.sqlite"]);
    assert(!HGSaveLocalLinks(@{newKey:program}));
    HGSetTestLocalLinkDirectory(first);
    assert(HGReadLocalLink(html, &target) && [target isEqual:page]);
    HGSetTestLocalLinkDirectory(nil);
    assert([manager removeItemAtURL:first error:nil]);
    assert([manager removeItemAtURL:second error:nil]);
}
