import Foundation

@MainActor
protocol PrivateTabContext: AnyObject {
    var store: WorkspaceStore { get }
    var privateSync: PrivateTabSync { get }
    var hasPrivateEntries: Bool { get }
    func hasOrdinaryEntry(_ id: String) throws -> Bool
    func privateOpenIDs() -> [String]
    func checkPrivateEdits(_ id: String, automatic: Bool) throws
    func checkTransferDrafts(_ ids: Set<String>) throws
    func privateTabUpdates()
    func displayPrivateNotice(_ message: String?, replacing previous: String?)
    func showPrivateBackup(_ backup: String)
}
