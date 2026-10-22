import Compression
import Foundation
@testable import StoryMentor

/// Reads the ePub and Word files that 导出 writes, so tests can look inside them.
nonisolated struct LibraryZipReader {
    struct Entry {
        let path: String
        let method: UInt16
        let compressedSize: Int
        let size: Int
        let offset: Int
    }

    let entries: [Entry]
    private let data: Data

    init?(_ data: Data) {
        self.data = data
        guard let end = Self.endOfDirectory(in: data) else { return nil }
        let total = Int(Self.read16(data, end + 10))
        var cursor = Int(Self.read32(data, end + 16))
        var found: [Entry] = []
        for _ in 0..<total {
            guard cursor + 46 <= data.count, Self.read32(data, cursor) == 0x0201_4B50 else { return nil }
            let method = Self.read16(data, cursor + 10)
            let compressed = Int(Self.read32(data, cursor + 20))
            let size = Int(Self.read32(data, cursor + 24))
            let nameLength = Int(Self.read16(data, cursor + 28))
            let extraLength = Int(Self.read16(data, cursor + 30))
            let commentLength = Int(Self.read16(data, cursor + 32))
            let offset = Int(Self.read32(data, cursor + 42))
            guard cursor + 46 + nameLength <= data.count else { return nil }
            let nameData = data.subdata(in: (data.startIndex + cursor + 46)..<(data.startIndex + cursor + 46 + nameLength))
            let path = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            found.append(Entry(path: path, method: method, compressedSize: compressed, size: size, offset: offset))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        entries = found
    }

    var paths: [String] { entries.map(\.path) }

    /// A file's bytes, or nil when it is missing or packed some other way.
    func contents(of path: String) -> Data? {
        let wanted = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard let entry = entries.first(where: { $0.path == wanted })
            ?? entries.first(where: { $0.path.caseInsensitiveCompare(wanted) == .orderedSame }) else { return nil }
        return contents(of: entry)
    }

    func contents(of entry: Entry) -> Data? {
        let header = entry.offset
        guard header + 30 <= data.count, Self.read32(data, header) == 0x0403_4B50 else { return nil }
        let start = header + 30 + Int(Self.read16(data, header + 26)) + Int(Self.read16(data, header + 28))
        guard start + entry.compressedSize <= data.count else { return nil }
        let packed = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0: return packed
        case 8: return Self.inflate(packed, size: entry.size)
        default: return nil
        }
    }

    func text(of path: String) -> String? {
        contents(of: path).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func inflate(_ data: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        // Archives can lie about sizes; never take more than 512 MB.
        guard size <= 512 * 1_024 * 1_024 else { return nil }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, size,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? output : nil
    }

    private static func endOfDirectory(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 65_535)
        var index = data.count - 22
        while index >= lowest {
            if read32(data, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func read16(_ data: Data, _ offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    private static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base]) | UInt32(data[base + 1]) << 8 | UInt32(data[base + 2]) << 16 | UInt32(data[base + 3]) << 24
    }
}
