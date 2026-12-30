# Blood and ObjC own the UI. Keep editor tokenization identical across both clients.
desktop_syntax_sources() {
    syntax_sources=(
        apps/desktop/Sources/Editor/Formatting/{BloodGrammar,CodeAnalysis,CodeSyntax}.swift
    )
}

desktop_service_sources() {
    local LC_ALL=C
    local root=apps/desktop/Sources
    local work="$root/Workspace"
    desktop_syntax_sources
    sources=(
        "${syntax_sources[@]}"
        packages/outline-swift/Sources/*.swift
        "$root"/{AppChannel,UTF8Comparison}.swift
        "$root"/Worktree/*.swift "$root"/Document/OutlineFiles.swift
        "$root"/Auth/{AccountAPI,AccountHTTP,AuthKeychain,AuthSession,GoogleLogin,GoogleProfilePicture,OAuthCallback,SyncServer}.swift
        "$root"/Editor/Comments/{CommentAnchor,RowMention}.swift
        "$root"/Commands/{CommonCommands,CommandBindings,CommandShortcutInput,CommandWhen,CommandWhenParser,DesktopCommand,ShortcutResolver,ShortcutRule,ShortcutValidation}.swift
        "$work"/Settings/Shortcuts/ShortcutSearch.swift
        "$work"/Navigation/WorkspaceNavigation.swift
        "$work"/Find/{FindTypes,FindSearch,FindSource,FindPrivateTabs,FindDownload,FindRowOrder,FindResultLabels,FindExample}.swift
        "$work"/Find/{FindMatcher,FindMatcherField,FindMatcherRegex,FindMatchOrder}.swift
        "$work"/{RowRank,WorkspaceChange,WorkspaceContent,WorkspaceEdits,WorkspaceIDs,WorkspaceInlineStyle,WorkspaceSplice,WorkspaceTypes}.swift
        "$work"/Store/*.swift "$work"/Store/CRDT/*.swift
        "$work"/Sync/*.swift "$work"/Sync/CRDT/*.swift
        "$work"/Transfers/WorkspaceTransferAPI.swift
        "$work"/SyncUI/{SyncDownload,SyncLocation}.swift
        "$work"/PrivateTabs/{DraftComment,DraftEntries,DraftFolder,PrivateTabAssets,PrivateTabStore}.swift
        "$work"/PrivateTabs/Sync/*.swift
        "$work"/Library/{WorkspaceAccessChecks,WorkspaceChoice,WorkspaceLibrary,WorkspaceOpening}.swift
        "$work"/Collaboration/{CollaborationAPI,CollaborationAccess,MemberIdentity,DocumentLink}.swift
        "$work"/Comments/*.swift "$work"/Comments/UI/CommentMention.swift
        "$work"/Organizations/{OrganizationAPI,OrganizationAccess,OrganizationAgentAPI,OrganizationInvitationAPI}.swift
        "$work"/Presence/{DocumentViews,PresenceLocation}.swift
        "$work"/Publishing/{PublicationModel,PublicationEndpoint,PublicationReview}.swift
        apps/desktop/BloodUI/Services/*.swift
    )
}
