import Compression
import Foundation

/// Writes ZIP archives: an ePub and a Word document are both ZIP files.
/// Text parts are deflated; images and an ePub's `mimetype` are stored as
/// they are.
nonisolated struct LibraryZipWriter {
    private var body = Data()
    private var directory = Data()
    private var count = 0

    /// Adds a file. `compressed: false` stores it as is, as an ePub's
    /// `mimetype` must be.
    mutating func add(_ path: String, _ content: Data, compressed: Bool = true) {
        let name = Data(path.utf8)
        let crc = Self.crc32(content)
        let packed = compressed ? Self.deflate(content) : nil
        let method: UInt16 = packed == nil ? 0 : 8
        let stored = packed ?? content
        let offset = UInt32(body.count)
        let (time, date) = Self.dosStamp

        Self.append32(0x0403_4B50, to: &body)
        Self.append16(20, to: &body)
        Self.append16(0x0800, to: &body) // names are UTF-8
        Self.append16(method, to: &body)
        Self.append16(time, to: &body)
        Self.append16(date, to: &body)
        Self.append32(crc, to: &body)
        Self.append32(UInt32(stored.count), to: &body)
        Self.append32(UInt32(content.count), to: &body)
        Self.append16(UInt16(name.count), to: &body)
        Self.append16(0, to: &body)
        body.append(name)
        body.append(stored)

        Self.append32(0x0201_4B50, to: &directory)
        Self.append16(20, to: &directory)
        Self.append16(20, to: &directory)
        Self.append16(0x0800, to: &directory)
        Self.append16(method, to: &directory)
        Self.append16(time, to: &directory)
        Self.append16(date, to: &directory)
        Self.append32(crc, to: &directory)
        Self.append32(UInt32(stored.count), to: &directory)
        Self.append32(UInt32(content.count), to: &directory)
        Self.append16(UInt16(name.count), to: &directory)
        Self.append16(0, to: &directory) // extra
        Self.append16(0, to: &directory) // comment
        Self.append16(0, to: &directory) // disk
        Self.append16(0, to: &directory) // internal attributes
        Self.append32(0, to: &directory) // external attributes
        Self.append32(offset, to: &directory)
        directory.append(name)
        count += 1
    }

    mutating func add(_ path: String, text: String) {
        add(path, Data(text.utf8))
    }

    /// The archive: the files, then their directory.
    func finish() -> Data {
        var archive = body
        let offset = UInt32(archive.count)
        archive.append(directory)
        Self.append32(0x0605_4B50, to: &archive)
        Self.append16(0, to: &archive)
        Self.append16(0, to: &archive)
        Self.append16(UInt16(count), to: &archive)
        Self.append16(UInt16(count), to: &archive)
        Self.append32(UInt32(directory.count), to: &archive)
        Self.append32(offset, to: &archive)
        Self.append16(0, to: &archive)
        return archive
    }

    // MARK: Pieces

    private static func append16(_ value: UInt16, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static func append32(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    /// Now, as MS-DOS writes a time and a date.
    private static var dosStamp: (UInt16, UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second],
                                                                    from: Date())
        let time = UInt16(((parts.hour ?? 0) << 11) | ((parts.minute ?? 0) << 5) | ((parts.second ?? 0) / 2))
        let date = UInt16(((max((parts.year ?? 1980) - 1980, 0)) << 9) | ((parts.month ?? 1) << 5) | (parts.day ?? 1))
        return (time, date)
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { raw in
            for byte in raw.bindMemory(to: UInt8.self) {
                crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    /// Raw DEFLATE, or nil when it would not be smaller.
    static func deflate(_ data: Data) -> Data? {
        guard data.count > 64 else { return nil }
        let capacity = data.count + 1_024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                compression_encode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written < data.count else { return nil }
        return output.prefix(written)
    }
}
