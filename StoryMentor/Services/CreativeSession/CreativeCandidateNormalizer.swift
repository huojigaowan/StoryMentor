import Foundation

/// The formal editor removes Fountain-only character cue markers. Canonicalize
/// before hashing a candidate so a later view update cannot invalidate its receipt.
@MainActor
enum CreativeCandidateNormalizer {
    static func replacement(_ replacement: String, range: CreativeTextRange,
                            source: CreativeDocumentSnapshot,
                            writingGoal: CreativeWritingGoal? = nil) throws -> String {
        _ = try CreativeRevisionPolicy.validatedRange(range, in: source.text)
        let insertion: String
        if let writingGoal {
            try CreativeWritingScopePolicy.validate(goal: writingGoal, range: range, text: source.text)
            insertion = writingGoal.kind == .insertion
                ? lineSeparatedInsertion(replacement, at: range.location, in: source.text)
                : separatedInsertion(replacement, after: source.text)
        } else {
            insertion = replacement
        }
        let value = source.text as NSString
        let before = value.substring(to: range.location)
        let after = value.substring(from: range.location + range.length)
        let full = value.replacingCharacters(in: range.nsRange, with: insertion)
        let canonical = FountainParser.finalDraftEditorText(full) as NSString
        let prefixLength = before.utf16.count
        let suffixLength = after.utf16.count
        guard canonical.length >= prefixLength + suffixLength,
              canonical.substring(to: prefixLength).utf16.elementsEqual(before.utf16),
              canonical.substring(from: canonical.length - suffixLength).utf16.elementsEqual(after.utf16) else {
            throw WorkbenchError.message("这份试写会改变范围外的剧本格式标记，请扩大到完整段落后重试。")
        }
        let normalizedRange = CreativeTextRange(location: prefixLength,
            length: canonical.length - prefixLength - suffixLength)
        _ = try CreativeRevisionPolicy.validatedRange(normalizedRange, in: canonical as String)
        return canonical.substring(with: normalizedRange.nsRange)
    }

    /// Only add missing paragraph separators. Never trim the author's earlier
    /// text, silently duplicate the tail, or join a new cue to its last line.
    private static func separatedInsertion(_ replacement: String, after source: String) -> String {
        guard !replacement.isEmpty, !source.isEmpty else { return replacement }
        let trailing = source.reversed().prefix(2).prefix(while: { $0.isNewline }).count
        let leading = replacement.prefix(2).prefix(while: { $0.isNewline }).count
        let missing = max(0, 2 - trailing - leading)
        return String(repeating: "\n", count: missing) + replacement
    }

    /// An in-place stroke sits between two paragraphs. Fountain separates
    /// blocks with a blank line, so the new text gets one on each side; a cue
    /// after a speech would otherwise read as more of that speech. Existing
    /// blank lines count, and the author's text on either side is untouched.
    private static func lineSeparatedInsertion(_ replacement: String, at location: Int, in source: String) -> String {
        var body = Substring(replacement)
        while body.first?.isNewline == true { body.removeFirst() }
        while body.last?.isNewline == true { body.removeLast() }
        guard !body.isEmpty else { return "" }
        let value = source as NSString
        let before = value.substring(to: location)
        let after = value.substring(from: location)
        let breaksBefore = before.reversed().prefix(2).prefix(while: \.isNewline).count
        let breaksAfter = after.prefix(2).prefix(while: \.isNewline).count
        let leading = before.isEmpty ? 0 : max(0, 2 - breaksBefore)
        let trailing = after.isEmpty ? 0 : max(0, 2 - breaksAfter)
        return String(repeating: "\n", count: leading) + body + String(repeating: "\n", count: trailing)
    }
}
