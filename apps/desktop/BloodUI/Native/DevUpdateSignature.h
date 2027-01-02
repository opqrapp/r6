#pragma once
#import <Foundation/Foundation.h>

// The feed callback runs on the app's Blood thread. File I/O runs on a worker.
BOOL HGVerifyPreviewFeed(NSData *rawXML);
BOOL HGVerifyPreviewArchive(NSURL *file, NSString *signatureBase64);
