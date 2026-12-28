import AppKit

private func workspaceSeed(_ arguments: [String]) -> UInt64? {
    let option = "--workspace-seed"
    let matches = arguments.indices.filter { arguments[$0].hasPrefix(option) }
    guard let index = matches.first else { return 812001 }
    let values = arguments[arguments.index(after: index)...].prefix { !$0.hasPrefix("--") }
    guard matches.count == 1, arguments[index] == option, values.count == 1,
          let value = values.first else { return nil }
    return UInt64(value)
}

@MainActor
func checkSeededWorkspace() {
    precondition(workspaceSeed(["--workspace-seed", "42", "--sync"]) == 42)
    precondition(workspaceSeed(["--workspace-seed", "42", "43"]) == nil)
    precondition(workspaceSeed(["--workspace-seed=42"]) == nil)
    precondition(workspaceSeed(["--workspace-seed", "42", "--workspace-seed", "43"]) == nil)
    guard let seed = workspaceSeed(CommandLine.arguments) else {
        FileHandle.standardError.write(Data("--workspace-seed 다음에 시드 번호 하나를 지정하세요.\n".utf8))
        exit(2)
    }

    let checks: [(String, @MainActor (UInt64) throws -> Void)] = [
        ("배치", checkSeededPaneLayout),
        ("댓글", checkSeededComments),
        ("창", checkSeededPaneWindows),
        ("창 복원", checkSeededPaneCaret),
        ("분할 편집", checkSeededSplitEditing),
        ("검색", checkSeededFind),
        ("조직", checkSeededOrganizations),
        ("사이드바", checkSeededDock)
    ]
    var failures = [String]()
    for (name, check) in checks {
        do { try check(seed) }
        catch { failures.append("\(name) \(error)") }
    }
    if !failures.isEmpty {
        let details = failures.joined(separator: "\n")
        FileHandle.standardError.write(Data("시드 \(seed) 검사 실패\n\(details)\n".utf8))
        exit(EXIT_FAILURE)
    }
}
