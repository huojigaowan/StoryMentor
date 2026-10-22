import Foundation

/// Conservative three-way placement: a changed document is accepted only when
/// the unchanged selection and its immediate context have one exact location.
/// Repeated/edited anchors fail closed, including empty insertion selections.
nonisolated enum LibraryAISelectionAnchor {
    static func resolve(_ request: LibraryAIRequest, in text: String, sourceHash: String? = nil) throws -> CreativeTextRange {
        let source = text as NSString
        if (sourceHash ?? LockedBundleStore.hash(text)) == request.sourceHash {
            try LibraryAIObjectPolicy.validateRange(request.range.nsRange, in: source)
            guard source.substring(with: request.range.nsRange) == request.selectedText else {
                throw WorkbenchError.message("原选段校验不符，不能采用。")
            }
            return request.range
        }
        let before = String(request.before.suffix(96))
        let after = String(request.after.prefix(96))
        let needle = before + request.selectedText + after
        guard !needle.isEmpty else { throw conflict() }
        let match = source.range(of: needle, options: .literal)
        guard match.location != NSNotFound else { throw conflict() }
        let next = match.location + 1
        if next < source.length,
           source.range(of: needle, options: .literal, range: NSRange(location: next, length: source.length - next)).location != NSNotFound {
            throw WorkbenchError.message("原选段在当前文稿中有多个相同位置，请重新取入范围。")
        }
        // Empty context at a document boundary is meaningful. Do not reattach
        // a former beginning/end to an identical passage in the middle.
        if before.isEmpty && request.range.location == 0 && match.location != 0 { throw conflict() }
        if after.isEmpty && request.range.location + request.range.length == request.sourceUTF16Count,
           NSMaxRange(match) != source.length { throw conflict() }
        let range = CreativeTextRange(location: match.location + before.utf16.count, length: request.selectedText.utf16.count)
        try LibraryAIObjectPolicy.validateRange(range.nsRange, in: source)
        return range
    }

    static func rebased(_ request: LibraryAIRequest, onto text: String) throws -> LibraryAIRequest {
        let hash = LockedBundleStore.hash(text)
        var copy = request
        copy.range = try resolve(request, in: text, sourceHash: hash)
        copy.sourceHash = hash
        copy.sourceUTF16Count = text.utf16.count
        return copy
    }

    private static func conflict() -> WorkbenchError {
        .message("试稿对应的原句或相邻上下文已改动，不能安全合并。请重新取入范围；旧试稿仍保留。")
    }
}
