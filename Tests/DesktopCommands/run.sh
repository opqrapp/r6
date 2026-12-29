#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
src=apps/desktop/Sources
workspace="$src/Workspace"
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 \
    "$src"/Commands/{DesktopCommand,CommonCommands,CommandConflict,CommandBindings,CommandShortcutInput,ShortcutValidation,ShortcutRulesJSON,ShortcutComments,ShortcutResolver}.swift \
    "$src"/Commands/CommandWhen*.swift \
    "$src"/Editor/Formatting/WebLinks/WebLinkCommands.swift \
    "$workspace"/Panes/Layout/PaneDirection.swift \
    "$workspace"/Panes/UI/{PaneSplitCommand,PaneTabCommands,CompletedRowsCommands}.swift \
    "$workspace"/Comments/UI/CommentCommands.swift "$workspace"/Navigation/FindCommands.swift \
    "$workspace"/CommandPalette/CommandPaletteSearch.swift \
    "$workspace"/Settings/Shortcuts/ShortcutSearch.swift \
    apps/desktop/Tests/Commands/{CommandDefinitionChecks,CommandBindingChecks,CommandWhenChecks,ShortcutRuleChecks,CommandPaletteSearchChecks,ShortcutSearchChecks}.swift \
    Tests/DesktopCommands/main.swift \
    -o .build/command-definitions
.build/command-definitions
