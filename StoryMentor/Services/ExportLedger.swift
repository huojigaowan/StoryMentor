import CryptoKit
import Foundation

nonisolated struct ExportRecord: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var at: Date
    var fileName: String
    var sha256: String
    var watermark: String
}

/// Local export log. It stores no API keys. The visible page watermark is not claimed to be removable-proof.
nonisolated enum ExportLedger {
    static func append(fileName: String, data: Data, watermark: String, directory: URL? = nil) {
        let record = ExportRecord(
            id: UUID(),
            at: .now,
            fileName: fileName,
            sha256: sha256(data),
            watermark: watermark
        )
        do {
            let folder = try directory ?? defaultFolder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("export-records.json")
            var records: [ExportRecord] = []
            if let existing = try? Data(contentsOf: url) {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                records = (try? decoder.decode([ExportRecord].self, from: existing)) ?? []
            }
            records.append(record)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(records).write(to: url, options: .atomic)
        } catch {
            // The PDF is already on disk. A failed log must not pretend the export failed.
        }
    }

    static func defaultFolder() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent(ProductIdentity.applicationSupportFolder, isDirectory: true)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
