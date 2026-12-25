import Foundation

/// An explicit alternative to pasting tokens into the connection dialog on a developer's Mac.
enum WorkkitSync {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let tool = home.appending(path: "prjs/personal/workkit/workkit")
    static var isAvailable: Bool {
        WorktreeProfile.current == nil && FileManager.default.isExecutableFile(atPath: tool.path)
    }

    static func endpoint(channel: AppChannel, server: String, workspace: String) throws -> SyncEndpoint {
        guard WorktreeProfile.current == nil else {
            throw WorkspaceIssue("워크트리에서는 workkit 인증 정보를 사용하지 않습니다.")
        }
        guard server == channel.server else {
            throw WorkspaceIssue("workkit 인증 정보는 이 앱의 기본 서버에만 사용할 수 있습니다.")
        }
        let child = Process()
        child.executableURL = tool
        child.currentDirectoryURL = tool.deletingLastPathComponent()
        child.environment = [
            "HOME": home.path,
            "PATH": home.path + "/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        ]
        var keys = ["R6_SYNC_TOKEN"]
        if channel.requiresVMToken { keys.append("EXE_VM_TOKEN") }
        child.arguments = [
            "env", "run", "r6", "-e", channel.rawValue, "--", "python3", "-I", "-c",
            "import os,sys;sys.stdout.write(chr(10).join(os.environ[k] for k in sys.argv[1:]))"
        ] + keys
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        try child.run()
        let limit = SyncCredentials.maxTokenBytes + SyncCredentials.maxVMTokenBytes + 1
        let data = pipe.fileHandleForReading.readData(ofLength: limit + 1)
        pipe.fileHandleForReading.closeFile()
        child.waitUntilExit()
        guard child.terminationStatus == 0, data.count <= limit,
              let credentials = try? SyncCredentials(keychainData: data) else {
            throw WorkspaceIssue("workkit의 r6/\(channel.rawValue) 인증 정보와 fnox 설정을 확인하세요.")
        }
        return try SyncEndpoint(server: server, workspace: workspace, token: credentials.token,
                                vmToken: credentials.vmToken, channel: channel)
    }
}
