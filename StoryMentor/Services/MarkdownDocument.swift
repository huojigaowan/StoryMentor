import UniformTypeIdentifiers

extension UTType {
    nonisolated static var fountainScript: UTType {
        UTType(filenameExtension: "fountain") ?? .plainText
    }
}
