#import <AppKit/AppKit.h>
#import "outline.h"

// hg_action uses UTF-16 offsets and flipped content coordinates in points.
typedef NS_ENUM(uint64_t, HGAction) {
    HGSelect = 1, HGMark, HGInsert, HGFinish, HGCancel, HGUndo, HGRedo, HGNewline,
    HGDeleteBackward = 12, HGDeleteForward, HGMove, HGSelectAll,
    HGResize, HGFocus, HGBlink, HGScroll, HGMouseDown, HGDrag, HGMouseUp,
    HGVisualMove, HGTab, HGDeleteTo, HGCut, HGPaste, HGCopy,
    HGPoll = 30, HGAutosave, HGStart, HGStop, HGClearEffect, HGDragTick = 39
};

typedef struct {
    HGAction op;
    uint64_t a, b, c, d;
    double x, y;
} HGEvent;

typedef NS_ENUM(uint64_t, HGQuery) {
    HGSelectionStart, HGSelectionLength, HGMarkedStart, HGMarkedLength,
    HGCanUndo, HGCanRedo, HGLength, HGActiveEnd, HGBlinkDelay, HGDocument, HGReady,
    HGDirty, HGEffect, HGField, HGWritable, HGNight
};

@interface HGInputView : NSView <NSTextInputClient>
@property (nonatomic, readonly) uint64_t handle;
@property (nonatomic, readonly) uint64_t sessionHandle;
@property (nonatomic) uint64_t workspaceID;
@property (nonatomic, strong) NSValue *tabDropPoint;
- (instancetype)initWithFrame:(NSRect)frame handle:(uint64_t)handle;
- (BOOL)send:(HGEvent)event text:(NSString *)text;
- (void)refreshFocus;
- (void)paint;
@property(nonatomic, strong) CADisplayLink *motionDisplay;
@property(nonatomic, strong) NSTimer *dragTimer;
@property(nonatomic) BOOL trackingControlHint;
@end

@interface HGInputView (Motion)
- (void)advanceMotion;
- (void)scheduleMotion;
- (void)stopMotion;
@end

@interface HGInputView (PointerHover)
- (void)refreshDragCursor;
- (void)dismissControlHint;
@end

@interface HGInputView (Commands) <NSMenuItemValidation>
- (NSString *)textForKey:(uint64_t)key;
- (BOOL)prepareWordQuery;
- (BOOL)handleCommand:(SEL)selector;
- (void)rowClipboard:(NSMenuItem *)item;
- (void)performEdit:(NSMenuItem *)sender;
- (void)performCommand:(NSMenuItem *)sender;
@end

@interface HGInputView (Lifecycle)
- (void)runEffect;
- (void)openWhenReady:(NSURL *)url;
- (BOOL)flushEdits;
- (void)poll;
- (void)updateWorkspaceTitle;
- (void)start;
- (void)stop;
@end

@interface HGInputView (KeyBindings)
- (void)connectKeys;
- (void)disconnectKeys;
- (void)updateMenus;
@end

NSMenu *desktopMenu(void);

#ifndef R6_RELEASE
bool dp_find_example_available(void);
bool dp_find_example_active(void);
@interface HGInputView (SearchExample)
- (void)openFindExample:(id)sender;
@end
#endif

@interface HGInputView (OpenOutline)
- (void)chooseOutline:(id)sender;
@end

void openOutlineFile(NSURL *url);
BOOL flushFileWindows(void);
void closeFileWindows(void);
void setFilesLocked(BOOL locked);

void previewAttachment(HGInputView *view, NSURL *url);
void clearPreview(HGInputView *view);
void saveAttachment(HGInputView *view, NSURL *file);
void finishAttachment(NSURL *file, NSURL *target);

@interface HGInputView (TabMovement)
- (void)previewTabDrag:(NSEvent *)event;
- (BOOL)finishTabDrag:(NSEvent *)event;
@end

void adjustLoginWindow(HGInputView *view);
void updateLoginProgress(HGInputView *view, BOOL running);
void registerWorkspace(HGInputView *view);
HGInputView *explorerDestination(HGInputView *source, HGEvent *event, NSPoint press);
HGInputView *pollTarget(HGInputView *view);
BOOL flushWorkspaceWindows(void);
void closeWorkspaceWindows(void);
void syncWorkspaceWindows(HGInputView *view, uint64_t op);

@interface HGInputView (ExplorerClipboard)
- (BOOL)canEditExplorer:(HGAction)action;
- (BOOL)performExplorerEdit:(HGAction)action;
@end

void showComponentGallery(void);
void installWorkspaceChrome(NSWindow *window, HGInputView *editor);
@interface HGInputView (Appearance)
- (void)observeAppearance;
- (void)syncAppearance:(uint64_t)handle;
@end

@interface HGInputView (ClipboardPicture)
- (BOOL)canPastePicture:(NSPasteboard *)board;
- (void)refreshPaletteImage;
- (BOOL)cancelPicture;
- (BOOL)preparingPicture;
- (BOOL)preferPicture:(NSPasteboard *)board;
- (void)beginPicture;
@end

@interface HGInputView (ControlAccess)
- (NSArray *)controlElements;
- (BOOL)navigateControls:(NSEvent *)event;
@end
