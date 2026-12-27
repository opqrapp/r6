struct EditRandom {
    var state: UInt64

    mutating func pick<T>(_ choices: [T]) -> T {
        state = 2862933555777941757 &* state &+ 3037000493
        return choices[Int(state >> 32) % choices.count]
    }
}
