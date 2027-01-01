#import "SessionSheets.h"
#import "ArchiveSheet.h"
#import "../../../../packages/desktop-ui/Resources/DeskUIIconMask.h"
#import <objc/runtime.h>

static char archiveSheetKey;
static NSString *const sharedAccess = @"워크스페이스 전체 공유는 유지되어 복원 시 해당 외부인도 접근할 수 있습니다.";

void presentArchive(HGInputView *view, HGHostEffect effect, NSString *payload) {
    if (hg_query(view.sessionHandle, HGReady) != 1) return;
    HGArchiveSheet *sheet = objc_getAssociatedObject(view, &archiveSheetKey);
    if (!sheet) {
        if (effect == HGEffectArchiveError || effect == HGEffectArchiveComplete) {
            if (!payload.length) return;
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"아카이브";
            alert.informativeText = payload;
            HGPresentSessionSheet(view, alert, nil);
            return;
        }
        if (!view.window || view.window.attachedSheet) return;
        sheet = [[HGArchiveSheet alloc] init];
        sheet.editor = view;
        objc_setAssociatedObject(view, &archiveSheetKey, sheet, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        HGPresentSessionSheet(view, sheet, ^(NSModalResponse result) {
            sheet.editor = nil;
            if (objc_getAssociatedObject(view, &archiveSheetKey) != sheet) return;
            objc_setAssociatedObject(view, &archiveSheetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (result != NSModalResponseAbort) [view.window makeFirstResponder:view];
        });
    }
    [sheet receive:effect payload:payload];
}

@implementation HGArchiveSheet

- (NSButton *)button:(NSString *)title action:(SEL)action rect:(NSRect)rect {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.frame = rect;
    [self.contentView addSubview:button];
    return button;
}

- (NSTextField *)label:(NSRect)rect {
    NSTextField *label = [NSTextField wrappingLabelWithString:@""];
    label.frame = rect;
    [self.contentView addSubview:label];
    return label;
}

- (NSTextField *)input:(NSRect)rect prompt:(NSString *)prompt {
    NSTextField *field = [[NSTextField alloc] initWithFrame:rect];
    field.placeholderString = prompt;
    field.accessibilityLabel = prompt;
    field.delegate = self;
    [self.contentView addSubview:field];
    return field;
}

- (instancetype)init {
    self = [super initWithContentRect:NSMakeRect(0, 0, 566, 486) styleMask:NSWindowStyleMaskTitled
                            backing:NSBackingStoreBuffered defer:NO];
    if (!self) return nil;
    self.title = @"아카이브";
    _checked = [NSMutableSet set];
    _reviewed = [NSButton checkboxWithTitle:@"변경된 대상 확인" target:self action:@selector(updateSummary)];
    _reviewed.frame = NSMakeRect(386, 440, 160, 23);
    _reviewed.hidden = YES;
    [self.contentView addSubview:_reviewed];
    _titleLabel = [self label:NSMakeRect(20, 435, 526, 32)];
    _titleLabel.font = [NSFont boldSystemFontOfSize:17];
    _scope = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(16, 401, 190, 30) pullsDown:NO];
    _scope.target = self;
    _scope.action = @selector(scopeChanged);
    _scope.accessibilityLabel = @"아카이브 범위";
    [self.contentView addSubview:_scope];
    _filter = [[NSSearchField alloc] initWithFrame:NSMakeRect(214, 404, 128, 26)];
    _filter.placeholderString = @"이름으로 검색";
    _filter.delegate = self;
    [self.contentView addSubview:_filter];
    _selectAllButton = [self button:@"전체 선택" action:@selector(selectScope) rect:NSMakeRect(345, 400, 162, 32)];
    _more = [self button:@"" action:@selector(menuActions:) rect:NSMakeRect(507, 400, 42, 32)];
    _more.image = DeskUIIconTemplate(@"ellipsis");
    _more.imagePosition = NSImageOnly;
    _more.toolTip = @"아카이브 비우기";
    _more.accessibilityLabel = @"아카이브 작업";
    _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 200, 526, 194)];
    _scroll.hasVerticalScroller = YES;
    _scroll.borderType = NSBezelBorder;
    _table = [[NSTableView alloc] initWithFrame:_scroll.bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"items"];
    column.width = _scroll.bounds.size.width;
    [_table addTableColumn:column];
    _table.headerView = nil;
    _table.rowHeight = 50;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.delegate = self;
    _table.dataSource = self;
    _table.accessibilityLabel = @"보관 항목";
    _scroll.documentView = _table;
    [self.contentView addSubview:_scroll];
    _summary = [self label:NSMakeRect(20, 103, 526, 88)];
    _notice = [self label:NSMakeRect(20, 53, 526, 46)];
    _notice.textColor = NSColor.systemRedColor;
    _notice.selectable = YES;
    _nameInput = [self input:NSMakeRect(20, 130, 246, 24) prompt:@"새 이름 · 비우면 원래 이름"];
    _parentInput = [self input:NSMakeRect(273, 130, 273, 24) prompt:@"상위 컬렉션 이름 · 비우면 원래 위치"];
    _word = [self input:NSMakeRect(20, 20, 221, 26) prompt:@"확인 문구"];
    _back = [self button:@"취소" action:@selector(cancelOperation:) rect:NSMakeRect(248, 16, 94, 32)];
    _back.keyEquivalent = @"\e";
    _accept = [self button:@"" action:@selector(submit) rect:NSMakeRect(342, 16, 208, 32)];
    return self;
}

- (void)showMode:(ArchiveMode)mode rows:(NSArray *)rows {
    BOOL returning = self.mode == ArchiveRestore || self.mode == ArchivePurge;
    self.mode = mode;
    self.rows = rows;
    self.notice.stringValue = @"";
    self.notice.textColor = NSColor.systemRedColor;
    self.word.stringValue = self.nameInput.stringValue = self.parentInput.stringValue = @"";
    BOOL browse = mode == ArchiveBrowse;
    self.scope.hidden = self.filter.hidden = self.selectAllButton.hidden = self.more.hidden = !browse;
    self.nameInput.hidden = self.parentInput.hidden = mode != ArchiveRestore || [rows.firstObject[@"kind"] isEqual:@"workspace"];
    self.back.title = browse ? @"닫기" : @"취소";
    self.accept.hasDestructiveAction = mode == ArchivePurge;
    self.titleLabel.frame = NSMakeRect(20, 435, self.reviewed.hidden ? 526 : 355, 32);
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    if (mode == ArchiveRestore || mode == ArchiveMove) {
        self.scroll.frame = NSMakeRect(20, 270, 526, 156);
        self.summary.frame = self.nameInput.hidden ? NSMakeRect(20, 105, 526, 158) : NSMakeRect(20, 159, 526, 104);
    } else {
        self.scroll.frame = browse ? NSMakeRect(20, 200, 526, 194) : NSMakeRect(20, 223, 526, 203);
        self.summary.frame = NSMakeRect(20, 105, 526, browse ? 88 : 110);
    }
    if (mode == ArchiveMove) self.titleLabel.stringValue = [NSString stringWithFormat:@"%@ · 아카이브로 이동", rows.firstObject[@"group"]];
    else if (!browse) self.titleLabel.stringValue = [NSString stringWithFormat:@"%@ · %@", self.scope.title,
                                                     mode == ArchiveRestore ? @"복원" : @"영구 삭제 확인"];
    if (browse) {
        NSSet *checks = returning ? (self.checksBeforeEmptying ?: self.checked) : nil;
        self.checksBeforeEmptying = nil;
        [self reloadListKeepingChecks:checks];
    } else {
        [self.table reloadData];
        if (rows.count) [self.scroll.contentView scrollToPoint:NSZeroPoint];
        [self updateSummary];
    }
    [self makeFirstResponder:self.word.hidden ? self.back : self.word];
}

static NSString *workspaceShares(NSDictionary *item) {
    NSUInteger shared = [item[@"shared"] unsignedIntegerValue];
    if (!shared) return @"워크스페이스와 문서의 직접 공유는 0건입니다. 복원해도 외부인에게 다시 열리는 직접 공유는 없습니다.";
    return [NSString stringWithFormat:@"워크스페이스와 문서의 직접 공유 %lu건은 보관 중에도 유지됩니다. 복원하면 기존에 공유받은 외부인도 다시 접근할 수 있습니다.", shared];
}

- (void)updateSummary {
    NSArray *items = self.selection;
    BOOL space = NO;
    NSUInteger count = 0;
    for (NSDictionary *item in items) {
        space |= [item[@"kind"] isEqual:@"workspace"];
        NSUInteger n = [item[self.mode == ArchiveRestore ? @"restoreCount" : @"count"] unsignedIntegerValue];
        if (n > NSUIntegerMax - count) {
            self.notice.stringValue = @"대상 수를 확인하지 못했습니다.";
            self.accept.enabled = NO;
            return;
        }
        count += n;
    }
    self.required = @"";
    switch (self.mode) {
        case ArchiveBrowse:
            if (self.filter.stringValue.length && !self.allVisibleSelected) {
                self.selectAllButton.title = [NSString stringWithFormat:@"결과 %lu개 선택", self.rows.count];
                self.selectAllButton.accessibilityHelp = [NSString stringWithFormat:@"검색 결과 전체 선택 (%lu)", self.rows.count];
            } else {
                self.selectAllButton.title = self.allVisibleSelected ? @"선택 해제" : @"전체 선택";
                self.selectAllButton.accessibilityHelp = nil;
            }
            self.selectAllButton.enabled = self.rows.count && !self.busy && self.scopeComplete;
            if (!self.scope.selectedItem.representedObject) {
                self.summary.stringValue = @"이전 범위의 목록을 확인할 수 없습니다. 사용 가능한 범위를 다시 선택하세요.";
                break;
            }
            if (!self.scopeComplete) {
                self.summary.stringValue = @"이 기기에 없는 보관 자료가 있습니다. 해당 워크스페이스를 열고 동기화를 마쳐야 복원하거나 전체를 비울 수 있습니다.";
                break;
            }
            self.summary.stringValue = self.rows.count ?
                @"자동 만료 없이 보관합니다. 경로에는 보관 당시 이름이 표시될 수 있습니다. 검색을 해제하고 ⋯ 메뉴에서 이 범위만 비울 수 있습니다. 다른 사용자의 개인 자료는 제외됩니다." :
                self.filter.stringValue.length ? @"검색 결과가 없습니다." : @"아카이브가 비어 있습니다.";
            break;
        case ArchiveMove:
            if (space) {
                self.required = @"아카이브";
                self.summary.stringValue = [NSString stringWithFormat:
                    @"이 공간의 모든 자료를 보관합니다. 보관 중에는 구성원과 외부인 모두 접근할 수 없습니다.\n%@\n기존 웹 게시 링크는 폐기되며 복원해도 돌아오지 않습니다.",
                    workspaceShares(items.firstObject)];
            } else if ([items.firstObject[@"scope"] unsignedLongLongValue]) {
                self.summary.stringValue = [NSString stringWithFormat:
                    @"하위 포함 %lu개를 보관해 모든 구성원의 탐색기에서 숨깁니다. %@\n개별 문서 직접 공유와 웹 게시 링크는 종료되며 복원해도 돌아오지 않습니다.\n%@",
                    count, [items.firstObject[@"kind"] isEqual:@"folder"] ? @"내 개인 문서는 워크스페이스 최상위에 남깁니다." : @"",
                    sharedAccess];
            } else {
                self.summary.stringValue = @"내 개인 문서를 보관합니다. 웹 게시 링크는 동기화가 완료되면 종료되며 복원해도 돌아오지 않습니다.";
            }
            break;
        case ArchiveRestore: {
            if (space) self.required = @"복원";
            NSUInteger roots = self.scopeCount;
            NSUInteger nested = [items.firstObject[@"nested"] unsignedIntegerValue];
            if (!roots || nested > NSUIntegerMax - (roots - 1)) {
                self.notice.stringValue = @"복원 후 남는 항목 수를 확인할 수 없습니다. 목록을 다시 여세요.";
                self.accept.enabled = NO;
                return;
            }
            BOOL organization = [items.firstObject[@"scope"] unsignedLongLongValue] != 0;
            NSString *access = organization ? @"조직 구성원은 권한에 따라 접근합니다." : @"내 개인 자료로 복원합니다.";
            NSString *location = @"상위 컬렉션을 먼저 복원하거나 새 위치를 입력하세요. 최상위는 / 입니다.";
            if (space) {
                location = [workspaceShares(items.firstObject) stringByAppendingString:@"\n따로 보관한 하위 항목은 아카이브에 남습니다."];
            } else if (organization) {
                location = [NSString stringWithFormat:@"개별 문서 직접 공유는 복구되지 않습니다.\n%@\n%@", sharedAccess, location];
            }
            self.summary.stringValue = [NSString stringWithFormat:
                @"하위 포함 %lu개 복원 · 이 범위의 아카이브에 %lu개 남음\n%@ 웹 게시 링크는 복구되지 않습니다.\n%@",
                count, roots - 1 + nested, access, location];
            break;
        }
        case ArchivePurge: {
            if (space || count > 1 || items.count > 1) self.required = @"영구 삭제";
            NSUInteger total = self.scopeCount;
            NSAssert(total >= items.count, @"Archive selection is scoped to the visible organization");
            NSUInteger remaining = total - MIN(total, items.count);
            self.summary.stringValue = [NSString stringWithFormat:@"%@하위 포함 %lu개 · 이 범위에 %lu개 남음. %@%@\n경로에는 보관 당시 이름이 표시될 수 있습니다. 댓글과 첨부도 삭제되며 앱에서 복원할 수 없습니다. 기기 사본과 백업의 즉시 삭제는 보장하지 않습니다.",
                self.checksBeforeEmptying ? @"남길 항목은 체크를 해제하세요. " : @"",
                count, remaining, space ? @"별도 보관한 하위 자료도 포함됩니다. " : @"",
                [self.scope.selectedItem.representedObject unsignedLongLongValue] ? @"조직 전체에 적용됩니다." : @"내 개인 자료만 삭제됩니다."];
            break;
        }
    }
    self.word.hidden = !self.required.length;
    self.word.placeholderString = [NSString stringWithFormat:@"‘%@’ 입력", self.required];
    self.word.accessibilityLabel = self.word.placeholderString;
    self.accept.enabled = !self.busy && items.count &&
        (self.reviewed.hidden || self.reviewed.state == NSControlStateValueOn) && (!self.required.length || [self.word.stringValue isEqual:self.required]);
    if (self.mode == ArchiveMove) self.accept.title = @"아카이브로 이동";
    else if (self.mode == ArchiveRestore) self.accept.title = @"복원";
    else self.accept.title = items.count ? [NSString stringWithFormat:@"선택한 %lu개 영구 삭제%@", items.count, self.mode == ArchiveBrowse ? @"…" : @""] : @"선택 항목 영구 삭제…";
}

- (void)cancelOperation:(id)sender {
    if (self.busy) return;
    if (self.mode == ArchiveBrowse || self.mode == ArchiveMove) [self.sheetParent endSheet:self];
    else [self showMode:ArchiveBrowse rows:self.items];
}

- (void)setWaiting:(BOOL)waiting {
    self.busy = waiting;
    self.back.enabled = self.reviewed.enabled = self.word.enabled = self.nameInput.enabled = self.parentInput.enabled = !waiting;
    self.more.enabled = self.scope.enabled = self.filter.enabled = !waiting;
    [self.table reloadData];
    [self updateSummary];
}

- (void)submit {
    if (self.busy || !self.accept.enabled) return;
    if ([self.firstResponder isKindOfClass:NSTextView.class] && [(NSTextView *)self.firstResponder hasMarkedText]) return;
    if (self.mode == ArchiveBrowse) {
        [self showMode:ArchivePurge rows:self.selection];
        return;
    }
    NSString *action = self.mode == ArchiveMove ? @"archive" : self.mode == ArchiveRestore ? @"restore" : @"purge";
    NSDictionary *query = @{@"action":action, @"keys":[self.selection valueForKey:@"key"],
                             @"name":self.nameInput.stringValue, @"parent":self.parentInput.stringValue,
                             @"word":self.word.stringValue};
    NSData *json = [NSJSONSerialization dataWithJSONObject:query options:0 error:nil];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    [self setWaiting:YES];
    self.notice.stringValue = @"처리 결과를 확인하고 있습니다…";
    if (!text || ![self.editor send:(HGEvent){.op=HGArchiveCommit} text:text]) {
        [self setWaiting:NO];
        self.notice.stringValue = @"진행 중인 작업을 확인하고 다시 시도하세요.";
    }
}

- (void)refreshFailed:(NSString *)message {
    [self loadScopes:@[] preferred:nil];
    [self showMode:ArchiveBrowse rows:@[]];
    [self setWaiting:NO];
    self.notice.stringValue = self.refreshMessage.length ?
        [NSString stringWithFormat:@"%@\n%@", self.refreshMessage, message] : message;
    self.receipt = self.refreshMessage = nil;
}

- (void)receive:(HGHostEffect)effect payload:(NSString *)payload {
    if (effect == HGEffectArchiveError) {
        if (self.busy && self.mode == ArchiveBrowse) {
            [self refreshFailed:payload];
            return;
        }
        [self setWaiting:NO];
        self.notice.stringValue = payload;
        return;
    }
    if (effect == HGEffectArchiveComplete) {
        BOOL personal = self.mode == ArchiveMove && [self.rows.firstObject[@"scope"] isEqual:@0];
        if (self.mode == ArchiveMove && !personal && !payload.length) { [self.sheetParent endSheet:self]; return; }
        self.refreshMessage = payload;
        self.receipt = nil;
        if (!payload.length) {
            if (personal) self.refreshMessage = @"개인 문서의 게시 링크는 동기화가 완료되면 종료됩니다.";
            else if (self.mode == ArchiveRestore || self.mode == ArchivePurge) {
                self.receipt = [NSString stringWithFormat:@"%lu개 항목을 %@했습니다.", self.selection.count,
                                self.mode == ArchiveRestore ? @"복원" : @"영구 삭제"];
            }
        }
        self.notice.stringValue = self.refreshMessage.length ? self.refreshMessage : @"목록을 새로고침하고 있습니다…";
        self.reviewed.hidden = YES;
        self.mode = ArchiveBrowse;
        self.items = self.rows = @[];
        [self.table reloadData];
        [self.checked removeAllObjects];
        if (![self.editor send:(HGEvent){.op=HGArchiveList} text:nil]) {
            [self refreshFailed:@"목록을 다시 열어 결과를 확인하세요."];
        }
        return;
    }
    NSDictionary *result = [NSJSONSerialization JSONObjectWithData:[payload dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSString *feedback = result[@"message"] ?: @"";
    BOOL preview = effect == HGEffectArchivePreview;
    BOOL recheck = preview && [result[@"recheck"] boolValue];
    if (recheck && !feedback.length) feedback = @"대상이 바뀌었습니다. 새 목록을 확인하세요.";
    self.reviewed.hidden = !recheck;
    self.reviewed.state = NSControlStateValueOff;
    self.items = result[@"items"] ?: @[];
    NSNumber *preferred = preview ? self.items.firstObject[@"scope"] : self.scope.selectedItem.representedObject;
    [self loadScopes:preview ? self.items : result[@"scopes"] preferred:preferred];
    [self setWaiting:NO];
    [self showMode:preview ? ArchiveMove : ArchiveBrowse rows:self.items];
    if (!preview && self.refreshMessage.length) {
        feedback = [NSString stringWithFormat:@"%@ %@", self.refreshMessage, feedback];
    }
    if (!preview && self.receipt.length && !feedback.length && preferred &&
        [preferred isEqual:self.scope.selectedItem.representedObject] && self.scopeComplete) {
        feedback = [NSString stringWithFormat:@"%@ 이 범위에 %lu개 남았습니다.", self.receipt, self.scopeCount];
        self.notice.textColor = NSColor.labelColor;
    }
    self.receipt = self.refreshMessage = nil;
    self.notice.stringValue = feedback;
}
@end
