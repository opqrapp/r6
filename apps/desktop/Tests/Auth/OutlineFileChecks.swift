import AppKit

@MainActor
func checkOutlineFiles() async throws {
    let files = FileManager.default
    let type = "com.opqrapp.r6.outline"
    let origin = files.temporaryDirectory.appending(component: UUID().uuidString + ".r6")
    let exported = files.temporaryDirectory.appending(component: UUID().uuidString + ".r6")
    let outline = try Outline()
    try outline.setText("원본", at: 0)
    let original = try outline.data()
    try original.write(to: origin, options: .withoutOverwriting)
    defer { try? files.removeItem(at: origin) }
    let document = OutlineDocument()
    for channel in AppChannel.allCases where channel != AppChannel.current {
        let foreign = URL.applicationSupportDirectory.appending(path: channel.bundleIdentifier + "/Outlines/가.r6")
        do {
            _ = try OutlineFiles.restoring(target: foreign, source: origin)
            preconditionFailure("다른 환경에 저장하도록 복원함")
        } catch is WorkspaceIssue {}
        do {
            try document.read(from: foreign, ofType: type)
            preconditionFailure("다른 환경의 개요 파일 열기 허용")
        } catch is WorkspaceIssue {}
        do {
            try document.writeSafely(to: foreign, ofType: type, for: .saveAsOperation)
            preconditionFailure("다른 환경의 개요 파일 덮어쓰기 허용")
        } catch is WorkspaceIssue {}
    }

    let copy = try OutlineFiles.editingURL(origin)
    try document.read(from: copy, ofType: type)
    try outline.setText("편집", at: 0)
    let edited = try outline.data()
    try document.read(from: edited, ofType: type)
    try document.writeSafely(to: copy, ofType: type, for: .autosaveInPlaceOperation)
    if AppChannel.current == .prod {
        guard copy == origin, try Data(contentsOf: origin) == edited else { throw SyncFailure.invalid }
        return
    }
    defer { try? files.removeItem(at: copy) }
    let badType = origin.appendingPathExtension("txt")
    try original.write(to: badType, options: .withoutOverwriting)
    defer { try? files.removeItem(at: badType) }
    do {
        _ = try OutlineFiles.editingURL(badType)
        preconditionFailure("개요 파일이 아닌 자료를 사본으로 저장함")
    } catch CocoaError.fileReadCorruptFile {}
    let corrupt = origin.appendingPathExtension("r6")
    try Data("{}".utf8).write(to: corrupt, options: .withoutOverwriting)
    defer { try? files.removeItem(at: corrupt) }
    do {
        _ = try OutlineFiles.editingURL(corrupt)
        preconditionFailure("손상된 개요 파일을 사본으로 저장함")
    } catch CocoaError.fileReadCorruptFile {}
    let recovered = try OutlineFiles.restoring(target: corrupt, source: origin)
    defer { try? files.removeItem(at: recovered.source) }
    guard let recoveredURL = recovered.target, recoveredURL != corrupt, recoveredURL == recovered.source,
          try Data(contentsOf: recoveredURL) == original else { throw SyncFailure.invalid }
    guard copy != origin, try Data(contentsOf: origin) == original, try Data(contentsOf: copy) == edited,
          try OutlineFiles.editingURL(origin) == copy, try OutlineFiles.editingURL(copy) == copy,
          try OutlineFiles.restoring(target: origin, source: origin).target == copy else {
        throw SyncFailure.invalid
    }
    do {
        try document.writeSafely(to: origin, ofType: type, for: .autosaveInPlaceOperation)
        preconditionFailure("외부 원본 자동 저장 허용")
    } catch is WorkspaceIssue {}
    do {
        try await document.save(to: origin, ofType: type, for: .saveAsOperation)
        preconditionFailure("다른 이름 저장으로 원본 덮어쓰기 허용")
    } catch CocoaError.fileWriteFileExists {}
    do {
        try document.write(to: origin, ofType: type)
        preconditionFailure("외부 파일 직접 덮어쓰기 허용")
    } catch CocoaError.fileWriteFileExists {}
    guard try Data(contentsOf: origin) == original else { throw SyncFailure.invalid }

    try await document.save(to: exported, ofType: type, for: .saveAsOperation)
    defer { try? files.removeItem(at: exported) }
    let another = try OutlineFiles.editingURL(exported)
    defer { try? files.removeItem(at: another) }
    guard document.fileURL == another, try Data(contentsOf: exported) == edited else { throw SyncFailure.invalid }
    try edited.write(to: origin, options: .atomic)
    let updated = try OutlineFiles.editingURL(origin)
    defer { try? files.removeItem(at: updated) }
    guard updated != copy, updated != another, try Data(contentsOf: updated) == edited else {
        throw SyncFailure.invalid
    }
    print("개요 파일의 채널별 사본·재열기·원본 변경·저장 및 복원 검사 통과")
}
