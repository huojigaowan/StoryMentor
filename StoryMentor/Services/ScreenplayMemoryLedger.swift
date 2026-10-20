import CryptoKit
import Foundation

/// Hash chain of document events used by save and Final Draft export checks.
nonisolated struct ScreenplayMemoryLedger: Codable, Sendable, Equatable {
    nonisolated struct Event: Codable, Sendable, Equatable {
        let id: UUID
        let kind: String
        let payload: [String: String]
        let occurredAt: Date

        init(id: UUID = UUID(), kind: String, payload: [String: String] = [:], occurredAt: Date = Date()) {
            self.id = id
            self.kind = kind
            self.payload = payload
            self.occurredAt = occurredAt
        }
    }

    nonisolated struct Entry: Codable, Sendable, Equatable {
        let event: Event
        let previousHash: String
        let hash: String
    }

    private(set) var entries: [Entry]

    init(entries: [Entry] = []) {
        self.entries = entries
    }

    mutating func append(_ event: Event) {
        let previous = entries.last?.hash ?? "GENESIS"
        let hash = Self.digest(previousHash: previous, event: event)
        entries.append(Entry(event: event, previousHash: previous, hash: hash))
    }

    func verify() -> Bool {
        var previous = "GENESIS"
        for entry in entries {
            guard entry.previousHash == previous,
                  entry.hash == Self.digest(previousHash: previous, event: entry.event) else {
                return false
            }
            previous = entry.hash
        }
        return true
    }

    private static func digest(previousHash: String, event: Event) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = (try? encoder.encode(event)) ?? Data()
        var input = Data(previousHash.utf8)
        input.append(payload)
        return SHA256.hash(data: input).map { String(format: "%02x", $0) }.joined()
    }
}
