#import "InputView.h"

typedef NS_ENUM(NSUInteger, ArchiveMode) {
    ArchiveBrowse, ArchiveMove, ArchiveRestore, ArchivePurge
};

@interface HGArchiveSheet : NSPanel
@property(nonatomic, weak) HGInputView *editor;
@property(nonatomic) ArchiveMode mode;
@property(nonatomic) BOOL busy;
@property(nonatomic, copy) NSSet<NSNumber *> *checksBeforeEmptying;
@property(nonatomic, copy) NSArray<NSDictionary *> *items, *rows;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *checked;
@property(nonatomic, strong) NSPopUpButton *scope;
@property(nonatomic, strong) NSSearchField *filter;
@property(nonatomic, strong) NSTableView *table;
@property(nonatomic, strong) NSScrollView *scroll;
@property(nonatomic, strong) NSTextField *titleLabel, *summary, *notice, *word, *nameInput, *parentInput;
@property(nonatomic, strong) NSButton *selectAllButton, *more, *accept, *back, *reviewed;
@property(nonatomic, copy) NSString *required, *receipt, *refreshMessage;
- (void)receive:(HGHostEffect)effect payload:(NSString *)payload;
- (void)showMode:(ArchiveMode)mode rows:(NSArray *)rows;
- (void)updateSummary;
@end

@interface HGArchiveSheet (Table) <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate>
- (void)loadScopes:(NSArray<NSDictionary *> *)scopes preferred:(NSNumber *)preferred;
- (void)scopeChanged;
- (void)reloadListKeepingChecks:(NSSet<NSNumber *> *)checks;
- (BOOL)allVisibleSelected;
- (NSArray *)selection;
- (void)selectScope;
- (void)menuActions:(NSButton *)button;
- (NSUInteger)scopeCount;
- (BOOL)scopeComplete;
@end
