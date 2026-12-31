#pragma once
#import <Foundation/Foundation.h>

// Wire values for HGStoreCheckPath and HGStoreBeginPicture.
typedef NS_ENUM(uint64_t, HGPathKind) {
    HGPathOutline = 0,
    HGPathPages = 1,
    HGPathText = 2,
};

typedef NS_ENUM(uint64_t, HGPictureKind) {
    HGPictureUnknown = 0,
    HGPicturePNG = 1,
    HGPictureJPEG = 2,
    HGPictureTIFF = 3,
};
