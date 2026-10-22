import Foundation

nonisolated enum CreativeStoryMemoryIndex {
    /// Read the same paragraph boundaries used by scope capture. This preserves preambles, CRLF,
    /// combining marks and emoji; FountainSceneSnapshot.text deliberately trims presentation text.
    static func scenes(in sources: [CreativeDocumentSnapshot]) throws -> [CreativeStorySceneReference] {
        guard Set(sources.map(\.documentID)).count == sources.count,
              sources.allSatisfy({ $0.contentHash == LockedBundleStore.hash($0.text) }) else {
            throw WorkbenchError.message("故事正文来源重复或已变化，请重新打开故事记忆。")
        }
        var result: [CreativeStorySceneReference] = []
        for source in sources {
            try Task.checkCancellation()
            guard !source.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let headings = ResolvedScreenplaySceneIndex.headings(in: source.text, overrides: source.sceneHeadingOverrides ?? [])
            var starts = headings.map { (location: $0.utf16Range.location, heading: $0.trimmedText) }
            if starts.first?.location != 0 {
                starts.insert((location: 0, heading: headings.isEmpty ? "未标场正文" : "开场前正文"), at: 0)
            }
            for (index, start) in starts.enumerated() {
                try Task.checkCancellation()
                let end = index + 1 < starts.count ? starts[index + 1].location : source.text.utf16.count
                let range = CreativeTextRange(location: start.location, length: end - start.location)
                let indices = try CreativeRevisionPolicy.validatedRange(range, in: source.text)
                let exact = String(source.text[indices])
                guard !exact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let headingLine = headings.first { $0.utf16Range.location == start.location }
                let previewText = headingLine.map { String(exact.dropFirst($0.rawText.count)) } ?? exact
                result.append(CreativeStorySceneReference(documentID: source.documentID,
                    documentTitle: source.title.isEmpty ? "未命名正文" : source.title,
                    heading: start.heading, range: range, sourceHash: source.contentHash,
                    preview: preview(previewText)))
            }
        }
        return result
    }

    static func text(for reference: CreativeStorySceneReference, source: CreativeDocumentSnapshot) throws -> String {
        guard source.documentID == reference.documentID,
              source.contentHash == reference.sourceHash,
              source.contentHash == LockedBundleStore.hash(source.text) else {
            throw WorkbenchError.message("这段正文已更新，旧位置不能用于当前原文。请重新打开故事记忆后选择场次。")
        }
        let range = try CreativeRevisionPolicy.validatedRange(reference.range, in: source.text)
        return String(source.text[range])
    }

    static func evidence(for reference: CreativeStorySceneReference,
                         source: CreativeDocumentSnapshot) throws -> CreativeEvidenceReference {
        let quote = try text(for: reference, source: source)
        return CreativeEvidenceReference(id: UUID(), documentID: source.documentID,
            title: "\(reference.documentTitle) · \(reference.heading)", range: reference.range,
            quote: quote, note: "这是打开故事记忆时的正文快照，包含作者手写及已经采用的内容。重新打开可获取最新正文；它不是 AI 摘要或全剧一致性结论。",
            sourceHash: source.contentHash)
    }

    static func preview(_ text: String, limit: Int = 140) -> String {
        guard limit > 0 else { return "" }
        var result = ""
        var needsSpace = false
        var count = 0
        for character in text {
            if character.isWhitespace {
                needsSpace = !result.isEmpty
                continue
            }
            if count >= limit { return result + "…" }
            if needsSpace { result.append(" "); needsSpace = false }
            result.append(character)
            count += 1
        }
        return result
    }
}
