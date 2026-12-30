import AppKit

extension PaneWorkspace: PrivateTabContext {
    var hasPrivateEntries: Bool { !privateEntries.isEmpty }
    func hasOrdinaryEntry(_ id: String) -> Bool { byID[id] != nil }

    func privateOpenIDs() -> [String] {
        var ids = Set<String>()
        for window in windows {
            for group in window.paneLayout.groups {
                for tab in group.tabs where tab.id != group.previewTabID && tab.id != window.finding.tabs?.temporary {
                    guard let item = window.panes.contents[tab.id], item.space === self,
                          item.session.isPrivateTab else { continue }
                    ids.insert(item.session.id)
                }
            }
        }
        return ids.sorted()
    }

    func checkPrivateEdits(_ id: String, automatic: Bool) throws {
        for session in sessions where session.id == id && session.isPrivateTab {
            guard !session.dirty, !automatic || (!session.privateActionPending && session.privateForm == nil),
                  session.editors.allSatisfy({ $0.canFollow && !$0.isPreparingImagePaste }) else {
                throw SyncFailure.busy
            }
        }
    }

    func displayPrivateNotice(_ message: String?, replacing previous: String?) {
        for host in selectedWindows {
            guard let window = host.window, window.subtitle.isEmpty || window.subtitle == previous else { continue }
            window.subtitle = message ?? ""
        }
    }

    func showPrivateBackup(_ backup: String) {
        for host in windows {
            host.window?.subtitle = "다른 기기와 변경이 겹쳐 이 Mac의 내용을 ‘\(backup)’에 보관했습니다. ‘\(PaneTabCommands.newTab.current.toolTip)’에서 열 수 있습니다."
        }
    }
}
