import Foundation

// Canonically equivalent strings can have different UTF-16 offsets in TextKit.
func sameUTF8(_ lhs: String, _ rhs: String) -> Bool {
    guard lhs.isContiguousUTF8, rhs.isContiguousUTF8 else { return lhs.utf8.elementsEqual(rhs.utf8) }
    var left = lhs, right = rhs
    return left.withUTF8 { a in
        right.withUTF8 { b in
            guard a.count == b.count else { return false }
            guard let x = a.baseAddress, let y = b.baseAddress else { return a.isEmpty }
            return x == y || memcmp(x, y, a.count) == 0
        }
    }
}
