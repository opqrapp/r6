import Foundation
import Synchronization

// Blood retains the positioned spans of unchanged rows. Retain one previous
// analysis for incremental tokenization of the block currently being edited.
// CodeAnalysis verifies identical line bytes and incoming state before reuse.
private let lastBlock = Mutex<(language: String, analysis: CodeAnalysis)?>(nil)

// The output is a flat sequence of UTF-16 start, length, and two packed sRGB
// colors. No Swift objects or temporary buffers outlive the call on the wire.
@_cdecl("dp_syntax")
public func desktopSyntax(
    _ source: UnsafePointer<UInt8>?, _ count: Int, _ name: UnsafePointer<UInt8>?, _ nameLength: Int,
    _ output: UnsafeMutablePointer<UInt64>?, _ capacity: Int
) -> UInt64 {
    guard let source, let name, let output, capacity >= 3,
          (1...CodeAnalysis.maxLength * 3).contains(count), (1...32).contains(nameLength),
          let language = String(bytes: UnsafeBufferPointer(start: name, count: nameLength), encoding: .utf8),
          let text = String(bytes: UnsafeBufferPointer(start: source, count: count), encoding: .utf8)
    else { return 0 }
    let block = text.replacingOccurrences(of: "\n", with: "\u{2028}")
    let analysis = lastBlock.withLock { cache -> CodeAnalysis? in
        let previous = cache?.language == language ? cache?.analysis : nil
        let next = CodeAnalysis.analyzeBlock(block, language: language, previous: previous)
        cache = next.map { (language, $0) }
        return next
    }
    guard let analysis else { return 0 }
    var used = 0
    var offset = 0
    for line in analysis.lines {
        for token in line.tokens {
            guard capacity - used >= 3 else { return 0 }
            output[used] = UInt64(offset + token.range.location)
            output[used + 1] = UInt64(token.range.length)
            let rgb = token.rgb
            output[used + 2] = (1 << 48) | UInt64(rgb.dark) << 24 | UInt64(rgb.light)
            used += 3
        }
        offset += line.text.utf16.count + 1
    }
    return UInt64(used / 3)
}

// The header and language menu share CodeSyntax's registered names and order.
private let syntaxCatalog = try? JSONEncoder().encode(
    CodeSyntax.languages.map { ["id": $0.id, "title": $0.title] }
)

@_cdecl("dp_syntax_languages")
public func desktopSyntaxLanguages(_ output: UnsafeMutablePointer<UInt8>?, _ capacity: Int) -> UInt64 {
    guard let syntaxCatalog, let output, capacity >= syntaxCatalog.count else { return 0 }
    syntaxCatalog.copyBytes(to: output, count: syntaxCatalog.count)
    return UInt64(syntaxCatalog.count)
}
