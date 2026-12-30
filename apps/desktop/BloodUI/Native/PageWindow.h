#pragma once
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

UTType *pageFileType(void);
void openPageWindow(NSURL *url);
BOOL flushPageWindows(void);
void closePageWindows(void);
void setPageWindowsLocked(BOOL locked);

NSOpenPanel *pageOpenPanel(BOOL workspace);
BOOL checkPagePath(NSURL *url, BOOL textSource);
BOOL handlePageImport(NSWindow *window, NSArray<NSURL *> *urls);
BOOL pageImportActive(void);
