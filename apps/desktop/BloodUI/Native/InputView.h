#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"

static inline NSString *HGDocumentWindowTitle(NSString *name) {
    return name.length ? [@"dotbeam - " stringByAppendingString:name] : @"dotbeam";
}

// hg_action uses UTF-16 offsets and flipped content coordinates in points.
typedef struct {
    HGAction op;
    uint64_t a, b, c, d;
    double x, y;
} HGEvent;

static inline BOOL organizationInput(HGAction field) {
    return field == HGNewOrganization || field == HGInviteEmail || field == HGInviteMessage ||
           field == HGAgentName || field == HGAgentInstructions || field == HGAgentHost || field == HGAgentModel ||
           field == HGAgentToken || field == HGRenameOrganization || field == HGDeleteOrganization || field == HGLeaveOrganization;
}

static inline BOOL inlineRenameInput(HGAction field) {
    return field == HGRename || field == HGRenameWorkspace || field == HGRenameOrganization ||
           field == HGDisplayName;
}

static inline BOOL inlineNameInput(HGAction field) {
    return inlineRenameInput(field) || field == HGNewCollection || field == HGNewDocument;
}

// Cocoa also sends insertNewlineIgnoringFieldEditor: for Control-O.
static inline BOOL fieldAllowsNewline(HGAction field, NSEventType type, unsigned short keyCode) {
    return !inlineRenameInput(field) ||
           (type == NSEventTypeKeyDown && (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter));
}

static inline BOOL spaceShareInput(HGAction field) {
    return field == HGShareModal || field == HGWorkspaceRead || field == HGWorkspaceWrite ||
           field == HGReplaceWithViewer || field == HGReplaceWithEditor;
}

static inline BOOL panelConsumesCompositionKey(HGAction field) {
    return inlineNameInput(field) || field == HGSearch || field == HGFilterShortcuts || field == HGTrashFilter ||
           field == HGFeedback || field == HGTrashName || field == HGTrashParent || field == HGSwitchServer || organizationInput(field) ||
           spaceShareInput(field);
}

static inline BOOL fieldIgnoresRepeatedEnter(HGAction field, BOOL enter, BOOL repeat) {
    return enter && repeat && (field == HGFeedback || inlineNameInput(field) || field == HGSwitchServer || field == HGReplaceInDocument ||
                               organizationInput(field) || spaceShareInput(field));
}

@interface HGInputView : NSView <NSTextInputClient>
@property (nonatomic, readonly) uint64_t handle;
@property (nonatomic, readonly) uint64_t sessionHandle;
@property (nonatomic) uint64_t workspaceID;
@property (nonatomic) uint64_t titledDocument;
@property (nonatomic, strong) NSValue *tabDropPoint;
- (instancetype)initWithFrame:(NSRect)frame handle:(uint64_t)handle;
- (BOOL)send:(HGEvent)event text:(NSString *)text;
- (BOOL)predatesInputTarget:(NSEvent *)event;
- (void)refreshFocus;
- (void)paint;
- (void)paintLiveSample;
- (void)updateLiveVisibility;
@property(nonatomic, readonly) BOOL measuresFrames;
@property(nonatomic, strong) CADisplayLink *motionDisplay;
@property(nonatomic, strong) NSTimer *dragTimer;
@property(nonatomic) BOOL trackingControlHint;
@property(nonatomic) BOOL inspecting;
@property(nonatomic) BOOL inspectionPinned;
@end

@interface HGInputView (Inspection)
- (BOOL)canInspect;
- (void)beginInspection:(BOOL)pin;
- (void)cancelInspection;
- (void)inspectionPointer:(NSEvent *)event;
- (void)inspectionKey:(NSEvent *)event;
@end

@interface HGInputView (Motion)
- (void)advanceMotion;
- (void)scheduleMotion;
- (void)stopMotion;
@end

@interface HGInputView (PointerHover)
- (void)refreshPointerCursor;
- (void)refreshPopoverCursor;
- (void)showPointer:(NSCursor *)cursor;
- (void)dismissControlHint;
@end

@interface HGInputView (Commands) <NSMenuItemValidation>
- (NSString *)textForKey:(HGTextKey)key;
- (BOOL)prepareWordQuery;
- (BOOL)copyText:(NSString *)text rich:(NSString *)rich markdown:(NSString *)markdown;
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
- (void)updateWindowTitleAfter:(HGAction)op;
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

void updateLoginProgress(HGInputView *view, BOOL running);
void registerWorkspace(HGInputView *view);
NSTimer *HGStartLivePerformance(HGInputView *primary);
HGInputView *explorerDestination(HGInputView *source, HGEvent *event, NSPoint press);
HGInputView *pollTarget(HGInputView *view);
BOOL flushWorkspaceWindows(void);
void closeWorkspaceWindows(void);
void syncWorkspaceWindows(HGInputView *view, HGAction op);

@interface HGInputView (ExplorerClipboard)
- (BOOL)canEditExplorer:(HGAction)action;
- (BOOL)performExplorerEdit:(HGAction)action;
@end

void showComponentGallery(void);
void showLogs(uint64_t target);
void showProfiler(HGInputView *source);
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
- (void)updateNameError;
- (BOOL)navigateControls:(NSEvent *)event;
@end
