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

func checkAppFont(_ font: NSFont?, size: CGFloat, hangul name: String) {
    guard let font else { preconditionFailure("글꼴이 지정되지 않았습니다.") }
    let sample = "r6한" as CFString
    let latin = CTFontCreateForString(font, sample, CFRange(location: 0, length: 2)) as NSFont
    let hangul = CTFontCreateForString(font, sample, CFRange(location: 2, length: 1)) as NSFont
    precondition(latin.familyName == NSFont.systemFont(ofSize: size).familyName && latin.pointSize == size)
    precondition(hangul.fontName == name && hangul.pointSize == size, "한글 글꼴 오류 \(hangul), 기대값 \(name) \(size)pt")
}
