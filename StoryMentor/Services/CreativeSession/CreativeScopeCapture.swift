import Foundation

nonisolated enum CreativeCaptureScope: String, CaseIterable, Identifiable, Sendable {
    case selection
    case scene
    case document
    case beginning
    case continuation
    case insertion

    var id: Self { self }

    var title: String {
        switch self {
        case .selection: "所选文字"
        case .scene: "当前这一场"
        case .document: "当前整集"
        case .beginning: "从想法起戏"
        case .continuation: "接着写"
        case .insertion: "在这里试一笔"
        }
    }

    var writingKind: CreativeWritingGoal.Kind? {
        switch self {
        case .beginning: .beginning
        case .continuation: .continuation
        case .insertion: .insertion
        case .selection, .scene, .document: nil
        }
    }
}

/// Resolves an author's writing scope from the current, flushed text buffer.
/// The model receives the text and stable IDs, never responsibility for offsets.
@MainActor
enum CreativeScopeCapture {
    static func range(
        in text: String,
        selection: NSRange,
        scope: CreativeCaptureScope,
        overrides: [FountainSceneHeadingOverride] = []
    ) throws -> NSRange {
        // An in-place stroke goes after the caret's paragraph. Other new
        // writing is independent of the cursor and appends at the end.
        if scope == .insertion {
            return try CreativeWritingScopePolicy.insertionRange(after: NSMaxRange(selection), in: text)
        }
        if let kind = scope.writingKind {
            return try CreativeWritingScopePolicy.range(for: kind, in: text)
        }
        let length = text.utf16.count
        guard selection.location != NSNotFound,
              selection.location >= 0, selection.length >= 0,
              selection.location <= length,
              selection.length <= length - selection.location else {
            throw WorkbenchError.message("光标位置已变化，请回到正文重新选择。")
        }

        let result: NSRange
        switch scope {
        case .selection:
            guard selection.length > 0 else {
                throw WorkbenchError.message("请先在正文中选择想要试写的文字。")
            }
            result = selection
        case .document:
            result = NSRange(location: 0, length: length)
        case .scene:
            let headings = ResolvedScreenplaySceneIndex.headings(in: text, overrides: overrides)
                .map(\.utf16Range.location)
            let start = headings.last(where: { $0 <= selection.location }) ?? 0
            let end = headings.first(where: { $0 > selection.location }) ?? length
            result = NSRange(location: start, length: end - start)
        case .beginning, .continuation, .insertion:
            throw WorkbenchError.message("请重新打开这一轮新写。")
        }

        guard let indices = Range(result, in: text),
              NSRange(indices, in: text) == result,
              String(text[indices]).utf16.count == result.length,
              text[..<indices.lowerBound].utf16.count == result.location else {
            throw WorkbenchError.message("范围没有落在完整字符边界，请重新选择这一场或所选文字。")
        }
        _ = try CreativeRevisionPolicy.validatedRange(CreativeTextRange(result), in: text)
        return result
    }

    static func excerpt(in text: String, range: NSRange) throws -> String {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= text.utf16.count,
              range.length <= text.utf16.count - range.location,
              let indices = Range(range, in: text), NSRange(indices, in: text) == range else {
            throw WorkbenchError.message("本轮原文范围无法读取，请重新选择。")
        }
        return String(text[indices])
    }

    /// Locks are local write protection. A whole-scene replacement cannot cross
    /// one, so explain that before a network request instead of at adoption.
    static func protectedSpans(in source: CreativeDocumentSnapshot, scope: NSRange,
                               locks: [TextSpanLock]) throws -> [CreativeProtectedSpan] {
        let text = source.text as NSString
        var ranges = Set<CreativeTextRange>()
        for lock in locks {
            guard !lock.excerpt.isEmpty, LockedBundleStore.hash(lock.excerpt) == lock.contentHash else {
                throw WorkbenchError.message("锁定原句为空或校验不符，请先复核文本锁。")
            }
            var location = 0
            while location < text.length {
                let found = text.range(of: lock.excerpt, options: .literal,
                    range: NSRange(location: location, length: text.length - location))
                guard found.location != NSNotFound else { break }
                let end = found.location + found.length
                let overlaps = scope.length == 0
                    ? scope.location > found.location && scope.location < end
                    : scope.location < end && found.location < scope.location + scope.length
                guard !overlaps else {
                    throw WorkbenchError.message("这个范围包含已锁定原句「\(String(lock.excerpt.prefix(28)))」。请选锁定文字之外的片段试写，或保留当前原稿。")
                }
                ranges.insert(CreativeTextRange(found))
                // Advance one composed character, so overlapping occurrences
                // such as “哈哈” within “哈哈哈” are both protected.
                location = NSMaxRange(text.rangeOfComposedCharacterSequence(at: found.location))
            }
        }
        return try ranges.sorted { $0.location < $1.location }.map {
            try CreativeRevisionPolicy.protectedSpan(document: source, range: $0)
        }
    }
}
