#pragma once
#import "LocalLinks.h"

// A successful lookup with no target is a link from another Mac.
BOOL HGReadLocalLink(NSString *href, NSURL **target);
BOOL HGReconnectLocalLink(NSString *href, NSURL *previous, NSURL *replacement);

#ifdef R6_BLOOD_TESTS
void HGSetTestLocalLinkDirectory(NSURL *directory);
#endif
