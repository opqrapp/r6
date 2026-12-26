/// A previous denial can arrive after rejoining the workspace. Only a successful
/// lookup started later for that workspace can supersede the denial.
@MainActor
final class WorkspaceAccessChecks {
    private(set) var latest: UInt64 = 0
    private var pending: [UInt64: String] = [:]

    func begin(_ workspace: String) -> UInt64 {
        latest += 1
        pending[latest] = workspace
        return latest
    }

    func confirm(_ visible: Set<String>, through boundary: UInt64) {
        for (check, workspace) in pending where check <= boundary && visible.contains(workspace) {
            pending.removeValue(forKey: check)
        }
    }

    func isCurrent(_ check: UInt64) -> Bool {
        pending[check] != nil
    }

    /// Returns false if newer evidence already retired this request.
    @discardableResult
    func finish(_ check: UInt64) -> Bool {
        pending.removeValue(forKey: check) != nil
    }
}
