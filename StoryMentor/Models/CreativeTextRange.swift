import Foundation

/// Offsets always refer to one immutable source snapshot. Models never calculate them.
nonisolated struct CreativeTextRange: Codable, Hashable, Sendable {
    let location: Int
    let length: Int

    init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    init(_ range: NSRange) {
        self.init(location: range.location, length: range.length)
    }

    var nsRange: NSRange { NSRange(location: location, length: length) }
}
