#import "ArchiveSheet.h"

@implementation HGArchiveSheet (Table)

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.rows.count; }
- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row { return NO; }

static NSString *archiveDetail(NSDictionary *item) {
    NSString *kind = @{@"workspace":@"워크스페이스", @"folder":@"컬렉션", @"document":@"문서"}[item[@"kind"]];
    return [NSString stringWithFormat:@"%@ · %@", kind ?: @"항목", item[@"detail"]];
}

// Use the same wrapping and width to measure and draw. A changed descendant
// or revoked share can be at the end of a long confirmation.
static NSTextField *reviewLabel(NSDictionary *item, CGFloat width, ArchiveMode mode) {
    NSString *text = [NSString stringWithFormat:@"%@\n%@", item[@"name"], archiveDetail(item)];
    if (![item[@"kind"] isEqual:@"workspace"]) {
        if (mode == ArchiveMove) {
            text = [text stringByAppendingString:@"\n댓글과 첨부도 함께 보관합니다."];
        } else if (mode == ArchiveRestore) {
            text = [text stringByAppendingString:
                @"\n댓글과 첨부도 함께 복원합니다. 경로에 보관 당시 이름이 표시될 수 있습니다. 위치를 비우면 이름이 바뀌어도 원래 상위 항목에 복원합니다."];
        }
    }
    NSTextField *field = [NSTextField wrappingLabelWithString:text];
    field.lineBreakMode = NSLineBreakByCharWrapping;
    field.maximumNumberOfLines = 0;
    CGFloat w = MAX(1, width - 52);
    NSSize size = [field.cell cellSizeForBounds:NSMakeRect(0, 0, w, CGFLOAT_MAX)];
    field.frame = NSMakeRect(30, 5, w, ceil(size.height) + 2);
    return field;
}

- (CGFloat)tableView:(NSTableView *)tableView heightOfRow:(NSInteger)row {
    if (self.mode == ArchiveBrowse) return 50;
    return MAX(50, reviewLabel(self.rows[row], tableView.bounds.size.width, self.mode).frame.size.height + 10);
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSDictionary *item = self.rows[row];
    CGFloat width = tableView.bounds.size.width;
    BOOL browse = self.mode == ArchiveBrowse;
    NSTextField *detail = browse ? [NSTextField labelWithString:archiveDetail(item)] : reviewLabel(item, width, self.mode);
    CGFloat height = browse ? 50 : MAX(50, detail.frame.size.height + 10);
    NSView *line = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    BOOL available = !self.busy && [item[@"canPurge"] boolValue];
    if (browse || self.checksBeforeEmptying) {
        NSButton *box = [NSButton checkboxWithTitle:browse ? item[@"name"] : @"" target:self action:@selector(toggle:)];
        box.frame = NSMakeRect(6, height - 24, browse ? width - 108 : 22, 22);
        box.accessibilityLabel = item[@"name"];
        box.tag = row;
        box.enabled = available;
        box.state = [self.checked containsObject:item[@"key"]] ? NSControlStateValueOn : NSControlStateValueOff;
        [line addSubview:box];
    }
    if (browse) {
        detail.textColor = NSColor.secondaryLabelColor;
        detail.frame = NSMakeRect(25, 4, width - 126, 20);
        detail.lineBreakMode = NSLineBreakByTruncatingTail;
        line.toolTip = [NSString stringWithFormat:@"%@\n%@", item[@"name"], detail.stringValue];
        NSButton *restore = [NSButton buttonWithTitle:@"복원…" target:self action:@selector(restore:)];
        restore.frame = NSMakeRect(width - 92, 9, 87, 32);
        restore.tag = row;
        restore.enabled = available;
        [line addSubview:restore];
    }
    [line addSubview:detail];
    return line;
}

// Empty scopes come from the directory. Do not switch the user's target
// when access changes between confirmation and the refreshed list.
- (void)loadScopes:(NSArray<NSDictionary *> *)scopes preferred:(NSNumber *)preferred {
    [self.scope removeAllItems];
    NSSet *occupied = [NSSet setWithArray:[self.items valueForKey:@"scope"]];
    NSInteger selected = -1;
    for (NSDictionary *row in scopes) {
        NSNumber *key = row[@"scope"];
        NSString *name = key.unsignedLongLongValue ? row[@"group"] : @"내 개인 자료";
        NSMenuItem *option = [[NSMenuItem alloc] initWithTitle:name action:nil keyEquivalent:@""];
        option.representedObject = key;
        if ([key isEqual:preferred] || (!preferred && selected < 0 && [occupied containsObject:key])) {
            selected = self.scope.numberOfItems;
        }
        [self.scope.menu addItem:option];
    }
    if (selected < 0 && !preferred && self.scope.numberOfItems) selected = 0;
    if (selected < 0) {
        NSMenuItem *missing = [[NSMenuItem alloc] initWithTitle:@"범위를 다시 선택하세요" action:nil keyEquivalent:@""];
        [self.scope.menu insertItem:missing atIndex:0];
        selected = 0;
    }
    [self.scope selectItemAtIndex:selected];
}

- (void)scopeChanged {
    if (self.busy || self.mode != ArchiveBrowse) return;
    self.filter.stringValue = @"";
    [self reloadListKeepingChecks:nil];
}

- (void)reloadListKeepingChecks:(NSSet<NSNumber *> *)checks {
    if (self.mode != ArchiveBrowse) return;
    self.titleLabel.stringValue = self.scope.selectedItem.representedObject ?
        [NSString stringWithFormat:@"%@ · 아카이브 %lu개", self.scope.title, self.scopeCount] : @"아카이브";
    self.titleLabel.toolTip = self.titleLabel.stringValue;
    self.notice.stringValue = @"";
    self.checked = [NSMutableSet set];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *item in self.items) {
        if (![item[@"scope"] isEqual:self.scope.selectedItem.representedObject]) continue;
        if (self.filter.stringValue.length && ![item[@"name"] localizedCaseInsensitiveContainsString:self.filter.stringValue]) continue;
        [rows addObject:item];
        if ([checks containsObject:item[@"key"]] && [item[@"canPurge"] boolValue]) [self.checked addObject:item[@"key"]];
    }
    self.rows = rows;
    [self.table reloadData];
    if (rows.count) [self.table scrollRowToVisible:0];
    [self updateSummary];
}

- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object == self.filter) [self reloadListKeepingChecks:nil];
    else if (note.object == self.word) [self updateSummary];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (selector != @selector(cancelOperation:) || textView.hasMarkedText) return NO;
    [self cancelOperation:nil];
    return YES;
}

- (NSArray *)selection {
    if (self.mode == ArchiveMove || self.mode == ArchiveRestore) return self.rows;
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *item in self.rows) if ([self.checked containsObject:item[@"key"]]) [items addObject:item];
    return items;
}

- (void)toggle:(NSButton *)box {
    NSNumber *key = self.rows[box.tag][@"key"];
    if (box.state == NSControlStateValueOn) [self.checked addObject:key];
    else [self.checked removeObject:key];
    self.word.stringValue = @"";
    [self updateSummary];
}

// Check the full scope even when a filter hides unavailable rows.
- (BOOL)scopeComplete {
    for (NSDictionary *item in self.items) {
        if ([item[@"scope"] isEqual:self.scope.selectedItem.representedObject] && ![item[@"canPurge"] boolValue]) return NO;
    }
    return YES;
}

- (BOOL)allVisibleSelected {
    return self.rows.count && self.checked.count == self.rows.count;
}

- (void)selectScope {
    if (self.busy || self.mode != ArchiveBrowse || !self.scopeComplete) return;
    if (self.allVisibleSelected) {
        [self.checked removeAllObjects];
    } else {
        for (NSDictionary *item in self.rows) [self.checked addObject:item[@"key"]];
    }
    [self.table reloadData];
    [self updateSummary];
}

- (void)menuActions:(NSButton *)button {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    NSMenuItem *item = [menu addItemWithTitle:@"이 아카이브 비우기…" action:@selector(emptyScope) keyEquivalent:@""];
    item.target = self;
    item.enabled = !self.busy && self.scopeComplete && self.rows.count && !self.filter.stringValue.length;
    if (!item.enabled) item.toolTip = @"검색을 해제하고 모든 항목의 삭제 권한을 확인하세요.";
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:button];
}

- (void)emptyScope {
    if (self.busy || !self.scopeComplete || self.filter.stringValue.length || !self.rows.count) return;
    self.checksBeforeEmptying = self.checked;
    [self.checked addObjectsFromArray:[self.rows valueForKey:@"key"]];
    [self showMode:ArchivePurge rows:self.rows];
}

- (void)restore:(NSButton *)sender {
    if (self.busy || ![self.rows[sender.tag][@"canPurge"] boolValue]) return;
    [self showMode:ArchiveRestore rows:@[self.rows[sender.tag]]];
}

- (NSUInteger)scopeCount {
    NSUInteger count = 0;
    for (NSDictionary *item in self.items) if ([item[@"scope"] isEqual:self.scope.selectedItem.representedObject]) count++;
    return count;
}

@end
