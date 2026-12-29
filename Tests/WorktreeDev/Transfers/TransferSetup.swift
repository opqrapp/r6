import Foundation

/// Each bundle gets a separate server, support directory and fixture accounts.
/// The setup command does not create an application, a window or a pasteboard.
@MainActor
struct TransferSetup {
    let scenario: TransferScenario
    let actor: WorkspaceLibrary
    let admin: WorkspaceLibrary
    let example: TransferExample

    private static func account(_ name: String, profile: WorktreeProfile) async throws -> WorkspaceLibrary {
        guard profile.isSync, let server = profile.server else { throw AccountError.invalid }
        let directory = try WorktreeProfile.applicationDirectory().appending(component: "Server")
        let tool = Bundle.main.bundleURL.appending(path: "Contents/Helpers/r6-test-fixture")
        let token = UUID().uuidString
        let user = try SyncServerFixture.seed(directory: directory, token: token, account: name, executable: tool)
        let api = AccountAPI(server: server.address, userID: user.userID, sessionToken: token)
        let library = try WorkspaceLibrary(api: api, profile: user, offline: false)
        try await library.refresh()
        return library
    }

    static func load() async throws -> Self {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "R6TransferScenario") as? String,
              let scenario = TransferScenario(rawValue: key),
              let profile = try WorktreeProfile.startup.get(), profile.isSync else { throw AccountError.configuration }
        let admin = try await account("mina", profile: profile)
        let actor = scenario == .approval ? try await account("jun", profile: profile) : admin
        let path = try WorktreeProfile.applicationDirectory().appending(component: "transfer-example.json")
        let example: TransferExample
        if FileManager.default.fileExists(atPath: path.path) {
            example = try JSONDecoder().decode(TransferExample.self, from: Data(contentsOf: path))
        } else {
            guard admin.choices.isEmpty, actor.choices.isEmpty else { throw WorkspaceStoreError.conflict }
            example = try await create(scenario, admin: admin, actor: actor, profile: profile)
            try JSONEncoder().encode(example).write(to: path, options: .withoutOverwriting)
        }
        return Self(scenario: scenario, actor: actor, admin: admin, example: example)
    }

    private static func create(_ scenario: TransferScenario, admin: WorkspaceLibrary,
                               actor: WorkspaceLibrary, profile: WorktreeProfile) async throws -> TransferExample {
        let sea = try await admin.api.createOrganization(name: "바다 팀")
        let destinationTeam = scenario == .organizations ? try await admin.api.createOrganization(name: "구름 팀") : sea
        if scenario == .approval {
            let invitation = try await admin.api.inviteOrganizationMember(actor.profile.email, to: sea.id)
            try await actor.api.acceptInvitation(invitation)
            try await actor.refresh()
        }
        try await admin.refresh()
        let source = scenario.sourceIsPersonal ? try await admin.openDefault()
            : try await admin.create(name: "기획", organizationID: sea.id)
        let target = scenario.targetIsPersonal ? try await actor.openDefault()
            : try await actor.create(name: scenario.targetName, organizationID: destinationTeam.id)
        let example = try TransferSamples.prepare(source, target: target, scenario: scenario)
        let from = try SyncEndpoint(api: admin.api, binding: source.binding)
        let to = try SyncEndpoint(api: actor.api, binding: target.binding)
        try await WorkspaceSync(store: source.store, endpoint: from).synchronize()
        try await WorkspaceSync(store: target.store, endpoint: to).synchronize()
        if scenario.sourceIsPersonal {
            guard let saved = try source.store.explorerEntries().first(where: { $0.id == example.plan }) else {
                throw SyncFailure.invalid
            }
            let space = PaneWorkspace(store: source.store)
            _ = try await space.privateSync.transferVersion(saved, endpoint: from)
        }
        if scenario == .shared {
            let guest = try await account("guest", profile: profile)
            let scope = ShareScope(workspace: example.target, document: nil)
            _ = try await admin.api.share(scope, with: guest.profile.email, as: .viewer)
        }
        try await admin.refresh()
        if actor !== admin { try await actor.refresh() }
        return example
    }

    func choice(_ id: String, in library: WorkspaceLibrary) throws -> WorkspaceChoice {
        guard let choice = library.choices.first(where: { $0.id == id }), choice.remote?.published == true else {
            throw AccountError.notFound
        }
        return choice
    }

    func openSource(in library: WorkspaceLibrary) async throws -> OpenWorkspace {
        let source = try await library.openChoice(choice(example.source, in: library))
        let endpoint = try SyncEndpoint(api: library.api, binding: source.binding)
        try await WorkspaceSync(store: source.store, endpoint: endpoint).synchronize()
        return source
    }

    func targetEntries() async throws -> [WorkspaceEntry] {
        let target = try await actor.openChoice(choice(example.target, in: actor))
        let endpoint = try SyncEndpoint(api: actor.api, binding: target.binding)
        try await WorkspaceSync(store: target.store, endpoint: endpoint).synchronize()
        return try target.store.explorerEntries()
    }

    // Verify the same API requests as a drop and a paste, stopping at the confirmation boundary.
    func verify() async throws {
        let source = try await openSource(in: actor)
        let target = try await actor.openChoice(choice(example.target, in: actor))
        let store = source.store
        let entries = try store.explorerEntries()
        let pair = entries.filter { $0.id == example.plan || $0.id == example.quote }
        let linked = try store.transferLinks(pair)
        let drag = try verifyDrag(entries, target: target.store.entries())
        guard pair.count == 2, linked[example.plan]?.map(\.id) == [example.prices],
              try target.store.entries().contains(where: { $0.id == example.folder && $0.kind == .folder }),
              try choice(example.source, in: actor).remote?.inherited == (scenario == .approval) ||
                  (scenario != .approval && actor === admin) else { throw SyncFailure.invalid }
        var versions = [String: Int64]()
        if scenario.sourceIsPersonal {
            versions[example.plan] = try store.privateTabStore().privateTabVersion(example.plan).remote
        }
        for option in [false, true] {
            let operation = drag.operation(mask: [.move, .copy], option: option, across: true)
            guard operation == (option ? .copy : .move) else { throw SyncFailure.invalid }
            for include in [false, true] {
                let ids = drag.entries.map(\.id) + (include ? [example.prices] : [])
                let request = try WorkspaceTransferRequest(destination: example.target, parent: example.folder,
                    entries: ids.sorted(), move: operation == .move, sourceSeq: store.syncCursor(),
                    destinationSeq: target.store.syncCursor(), private: versions)
                do {
                    let result = try await request.send(from: example.source, api: actor.api)
                    guard scenario != .shared, result.ids.count == ids.count,
                          result.externalLinks == (include ? 0 : 1),
                          result.approval == (scenario == .approval ? "required" : nil) else { throw SyncFailure.invalid }
                } catch AccountError.transfer("transfer-guest") where scenario == .shared {}
            }
        }
        guard try !target.store.entries().contains(where: { $0.parent == example.folder }) else { throw SyncFailure.invalid }
    }

    private func verifyDrag(_ entries: [WorkspaceEntry], target: [WorkspaceEntry]) throws -> SidebarFileDrag {
        let source = SidebarSpace()
        source.choice = try choice(example.source, in: actor)
        source.update(entries)
        let destination = SidebarSpace()
        destination.choice = try choice(example.target, in: actor)
        destination.update(target)
        guard let plan = source.items[example.plan], let quote = source.items[example.quote],
              let folder = destination.items[example.folder],
              let drag = SidebarFileDrag([plan, quote]), SidebarFileDrag([plan, folder]) == nil,
              SidebarFileDrag([plan, plan]) == nil, SidebarFileDrag([plan])?.entries.count == 1,
              drag.operation(mask: .copy, option: false, across: true) == .copy,
              drag.operation(mask: .copy, option: true, across: false).isEmpty,
              drag.destination(plan, active: source) == nil else { throw SyncFailure.invalid }
        // Changing or collapsing the source preview must not alter what is being dragged.
        source.update([])
        guard drag.entries.map(\.id) == [example.plan, example.quote],
              let (space, item) = drag.destination(folder, active: source), space === destination, item === folder,
              let (root, parent) = drag.destination(destination, active: source), root === destination, parent == nil
        else { throw SyncFailure.invalid }
        return drag
    }
}
