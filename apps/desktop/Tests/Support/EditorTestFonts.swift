import AppKit

// The command-line checks run from the repository root without an app bundle.
func registerEditorTestFonts() throws {
    let directory = URL(filePath: "apps/desktop/Vendor/NanumSquareNeo")
    for weight in ["Rg", "Bd", "Eb"] {
        let url = directory.appending(path: "NanumSquareNeoOTF-\(weight).otf")
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { continue }
        guard let failure = error?.takeRetainedValue() else { preconditionFailure("글꼴 등록 실패 \(url.path)") }
        let reason = CTFontManagerError(rawValue: CFErrorGetCode(failure))
        if reason != .alreadyRegistered && reason != .duplicatedName { throw failure }
    }
}
