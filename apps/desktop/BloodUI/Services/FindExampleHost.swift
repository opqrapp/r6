#if !R6_RELEASE
import Foundation

@MainActor
final class FindExampleHost {
    static let requested = ProcessInfo.processInfo.arguments.contains("--blood-find-example")
    static var available: Bool {
        WorktreeProfile.mode(for: Bundle.main.bundleIdentifier ?? "") == .local
    }
    let example: FindExample
    let lease: WorkspaceLease

    init(directory: URL) throws {
        let sample = try FindExample(in: directory)
        guard try WorkspaceStore.readBinding(sample.store.db) == nil else { throw WorkspaceStoreError.conflict }
        example = sample
        lease = try WorkspaceLease(url: sample.store.url)
        sample.store.findExampleTitles = sample.titles
    }

    static func settings() throws -> Data {
        struct Options: Encodable {
            let term: String
            let flags: Int
            init(_ state: FindSearch) {
                term = state.query
                flags = state.options.matchCase ? 2 : 0
            }
        }
        struct Seed: Encodable {
            let query = FindExample.query
            let pins = FindExample.pins.map(Options.init)
            let recent = FindExample.recent.map(Options.init)
        }
        return try JSONEncoder().encode(Seed())
    }
}

@MainActor
@_cdecl("dp_find_example_available")
func desktopFindExampleAvailable() -> Bool {
    FindExampleHost.available && !FindExampleHost.requested
}

@MainActor
@_cdecl("dp_find_example_active")
func desktopFindExampleActive() -> Bool { FindExampleHost.requested }
#endif
