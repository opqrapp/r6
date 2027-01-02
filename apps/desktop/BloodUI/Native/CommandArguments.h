#pragma once
#import "CommandCodes.h"

// Numeric values are the hg_action / hg_binding wire contract.
// The action determines which argument domain occupies the same slot.
typedef NS_ENUM(uint64_t, HGSelectionMode) {
    HGMoveCaret = 0,
    HGExtendSelection = 1,
    HGSetAnchor = 2,
    HGCollapseStart = 3,
    HGCollapseEnd = 4,
};

typedef NS_ENUM(uint64_t, HGTextMotion) {
    HGMoveBackward = 0,
    HGMoveForward = 1,
    HGMoveDocumentStart = 2,
    HGMoveDocumentEnd = 3,
    HGMoveParagraphStart = 4,
    HGMoveParagraphEnd = 5,
    HGMovePageUp = 6,
    HGMovePageDown = 7,
};

typedef NS_ENUM(uint64_t, HGVisualMotion) {
    HGVisualUp = 0,
    HGVisualDown = 1,
    HGVisualLineStart = 2,
    HGVisualLineEnd = 3,
    HGVisualWordBackward = 4,
    HGVisualWordForward = 5,
};

typedef NS_ENUM(uint64_t, HGSaveMode) {
    HGSaveSynchronous = 0,
    HGSaveBackground = 1,
};

typedef NS_OPTIONS(uint64_t, HGKeyModifiers) {
    HGKeyUnmodified = 0,
    HGKeyCommand = 1,
    HGKeyShift = 2,
    HGKeyOption = 4,
    HGKeyControl = 8,
};

typedef NS_OPTIONS(uint64_t, HGPointerModifiers) {
    HGPointerShift = 1,
    HGPointerOption = 2,
    HGPointerCommand = 4,
    HGPointerControl = 8,
};

typedef NS_ENUM(uint64_t, HGDragUpdate) {
    HGDragTimerFired = 0,
    HGDragModifiersChanged = 1,
};

typedef NS_ENUM(uint64_t, HGRowEdit) {
    HGRowNewChild = 3,
    HGRowDuplicate = 9,
    HGRowDelete = 10,
    HGRowIndent = 12,
    HGRowOutdent = 13,
    HGRowMoveUp = 14,
    HGRowMoveDown = 15,
    HGRowGroup = 19,
};

typedef NS_ENUM(uint64_t, HGParagraphStyle) {
    HGStyleBody = 0,
    HGStyleHeading1 = 1,
    HGStyleHeading2 = 2,
    HGStyleHeading3 = 3,
    HGStyleHeading4 = 4,
    HGStyleHeading5 = 5,
    HGStyleHeading6 = 6,
    HGStyleQuote = 7,
    HGStyleNumbered = 8,
    HGStyleTodo = 9,
    HGStyleCompleted = 10,
    HGStyleCodeBlock = 11,
};

typedef NS_ENUM(uint64_t, HGFoldMode) {
    HGFoldCurrent = 0,
    HGUnfoldCurrent = 1,
    HGFoldDescendants = 2,
    HGUnfoldDescendants = 3,
    HGFoldAll = 4,
    HGUnfoldAll = 5,
};

typedef NS_ENUM(uint64_t, HGReturnMode) {
    HGPlainReturn = 0,
    HGShiftReturn = 1,
    HGOptionReturn = 2,
};

typedef NS_ENUM(uint64_t, HGDocumentFindField) {
    HGFindField = 0,
    HGReplaceField = 1,
};

typedef NS_ENUM(uint64_t, HGFindDirection) {
    HGFindForward = 0,
    HGFindBackward = 1,
};

typedef NS_OPTIONS(uint64_t, HGInlineStyleMask) {
    HGStyleBold = 1,
    HGStyleItalic = 2,
    HGStyleStrikethrough = 4,
    HGStyleInlineCode = 8,
};

typedef NS_ENUM(uint64_t, HGZoomTarget) {
    HGZoomBranch = 0,
    HGZoomParent = 1,
    HGZoomRoot = 2,
};

typedef NS_ENUM(uint64_t, HGRowSelection) {
    HGSelectBranch = 1,
};

typedef NS_ENUM(uint64_t, HGPaneDirection) {
    HGPaneRight = 0,
    HGPaneDown = 1,
    HGPaneLeft = 2,
    HGPaneUp = 3,
};

typedef NS_ENUM(uint64_t, HGTabOrder) {
    HGTabPosition = 0,
    HGTabHistory = 1,
};

typedef NS_ENUM(uint64_t, HGSidebarTool) {
    HGToolSpaces = 1,
    HGToolFavorites = 2,
    HGToolSearch = 3,
    HGToolOrganization = 4,
    HGToolInbox = 5,
    HGToolSettings = 6,
    HGToolDiscussion = 7,
    HGToolSharing = 8,
    HGToolPublication = 9,
    HGToolWorkspace = 10,
    HGToolShortcuts = 14,
    HGToolReaders = 17,
};

typedef NS_ENUM(uint64_t, HGSettingOption) {
    HGSettingResetSize = 0,
    HGSettingNightWriting = 1,
    HGSettingSmaller = 2,
    HGSettingLarger = 3,
    HGSettingMotion = 4,
    HGSettingSidebarSide = 6,
    HGSettingReplacements = 9,
    HGSettingReplacementInput = 11,
    HGSettingReplacementOutput = 12,
    HGSettingAddReplacement = 13,
    HGSettingSaveReplacements = 15,
    HGSettingSystem = 20,
    HGSettingLight = 21,
    HGSettingDark = 22,
};

typedef NS_ENUM(uint64_t, HGSyncOption) {
    HGSyncPause = 0,
    HGSyncNow = 1,
    HGSyncSettings = 2,
    HGSyncRecover = 3,
};

typedef NS_ENUM(uint64_t, HGTabDirection) {
    HGTabLeft = 0,
    HGTabRight = 1,
};

typedef NS_ENUM(uint64_t, HGPaneStep) {
    HGPanePrevious = 0,
    HGPaneNext = 1,
};

typedef NS_ENUM(uint64_t, HGAccountOption) {
    HGAccountRoot = 0,
    HGAccountAppearance = 2,
};

typedef NS_ENUM(uint64_t, HGAttachmentOption) {
    HGAttachmentOpen = 0,
    HGAttachmentCopyImage = 1,
    HGAttachmentSaveCopy = 2,
};

typedef NS_ENUM(uint64_t, HGFindFilter) {
    HGFindCaseSensitive = 2,
    HGFindAllSpaces = 12,
    HGFindCurrentDocument = 13,
};

typedef NS_ENUM(uint64_t, HGSelectionUnit) {
    HGSelectionWord = 0,
    HGSelectionSentence = 1,
    HGSelectionParagraph = 2,
    HGSelectionExpand = 3,
    HGSelectionShrink = 4,
};

typedef NS_ENUM(uint64_t, HGControlNavigation) {
    HGControlNextGroup = 1,
    HGControlPreviousGroup = 2,
    HGControlNext = 3,
    HGControlPrevious = 4,
    HGControlFirst = 5,
    HGControlLast = 6,
    HGControlActivate = 7,
    HGControlCancel = 8,
    HGControlMenu = 9,
};

typedef NS_ENUM(uint64_t, HGControlOption) {
    HGReleaseFocus = 1,
};

typedef NS_ENUM(uint64_t, HGCreateMode) {
    HGCreateNumbered = 1,
};

typedef NS_ENUM(uint64_t, HGShortcutOption) {
    HGShortcutAll = 0,
    HGShortcutUser = 1,
    HGShortcutSelect = 2,
    HGShortcutRecordSearch = 3,
    HGShortcutSave = 12,
    HGShortcutResumeRecording = 13,
    HGShortcutBody = 31,
    HGShortcutGroup = 32,
    HGAllShortcutGroups = 33,
    HGAssignedShortcuts = 34,
};

typedef NS_ENUM(uint64_t, HGPanelVisibility) {
    HGPanelShow = 1,
    HGPanelHide = 2,
    HGPanelShowInvitations = 4,
};

typedef NS_ENUM(uint64_t, HGDockColumn) {
    HGDockMain = 0,
    HGDockOther = 1,
};

typedef NS_ENUM(uint64_t, HGArgument) {
    HGNoArgument = 0,
};
