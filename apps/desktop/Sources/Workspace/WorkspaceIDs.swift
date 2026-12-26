// Blood allocates consecutive IDs, but deletion and undo can leave holes.
// Undo and autosave share the page table until a row is inserted or removed.
struct WorkspaceIDs: Sendable {
    private static let pageSize: UInt64 = 128
    private var pages: [UInt64: [String?]] = [:]
    private(set) var count = 0

    mutating func reserveCapacity(_ rows: Int) {
        pages.reserveCapacity(rows / Int(Self.pageSize) + 1)
    }

    subscript(id: UInt64) -> String? {
        get { pages[id / Self.pageSize]?[Int(id % Self.pageSize)] }
        set {
            let page = id / Self.pageSize
            let slot = Int(id % Self.pageSize)
            if let newValue {
                if pages[page]?[slot] == nil { count += 1 }
                // Mutate the stored array in place so a batch copies each shared page only once.
                pages[page, default: Array(repeating: nil, count: Int(Self.pageSize))][slot] = newValue
            } else if pages[page]?[slot] != nil {
                pages[page]?[slot] = nil
                count -= 1
                if pages[page]?.allSatisfy({ $0 == nil }) == true { pages.removeValue(forKey: page) }
            }
        }
    }
}
