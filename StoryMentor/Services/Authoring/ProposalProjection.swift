import Foundation

/// One candidate shown on the real screenplay paper. The projection is its own
/// buffer: the formal text before the captured range, the candidate, and the
/// formal text after it. Only the candidate window is editable. The formal
/// document never receives these bytes until the author keeps them.
nonisolated struct ProposalProjection: Equatable, Sendable {
    /// A fresh editor, controller and undo stack per buffer. Candidate A's
    /// undo history can never be replayed into candidate B.
    let bufferID: UUID
    let branchID: UUID
    let revisionID: UUID
    let baselineHash: String
    let range: CreativeTextRange
    let prefix: String
    let suffix: String
    let original: String

    init(bufferID: UUID = UUID(), branchID: UUID, revisionID: UUID,
         baseline: String, range: CreativeTextRange) throws {
        let indices = try CreativeRevisionPolicy.validatedRange(range, in: baseline)
        self.bufferID = bufferID
        self.branchID = branchID
        self.revisionID = revisionID
        self.baselineHash = LockedBundleStore.hash(baseline)
        self.range = range
        self.prefix = String(baseline[..<indices.lowerBound])
        self.suffix = String(baseline[indices.upperBound...])
        self.original = String(baseline[indices])
    }

    var prefixUTF16: Int { prefix.utf16.count }
    var suffixUTF16: Int { suffix.utf16.count }

    func text(candidate: String) -> String { prefix + candidate + suffix }

    /// The candidate inside an edited projection, or nil when the fixed
    /// formal text around it no longer matches byte for byte.
    func candidate(in projected: String) -> String? {
        let value = projected as NSString
        guard value.length >= prefixUTF16 + suffixUTF16,
              value.substring(to: prefixUTF16).utf16.elementsEqual(prefix.utf16),
              value.substring(from: value.length - suffixUTF16).utf16.elementsEqual(suffix.utf16) else { return nil }
        return value.substring(with: NSRange(location: prefixUTF16,
                                             length: value.length - prefixUTF16 - suffixUTF16))
    }

    /// The candidate window in projection coordinates.
    func window(in projected: String) -> NSRange {
        let length = projected.utf16.count
        return NSRange(location: min(prefixUTF16, length),
                       length: max(0, length - prefixUTF16 - suffixUTF16))
    }

    /// Changed lines between the formal excerpt and the candidate.
    func hunks(candidate: String) -> [ProposalHunk] {
        ProposalDiff.hunks(original: original, candidate: candidate)
    }

    /// Formal element assignments carried onto the projection. Paragraphs
    /// after the replaced range shift by the line delta. Inside it, a line the
    /// candidate leaves unchanged keeps its formal element; changed lines have
    /// no formal identity in the candidate and fall back to inference.
    func projectedAssignments(_ formal: [ScreenplayParagraphElementAssignment],
                              candidate: String) -> [ScreenplayParagraphElementAssignment] {
        let baseline = prefix + original + suffix
        let projected = text(candidate: candidate)
        let before = FountainParser.paragraphs(in: baseline)
        let after = FountainParser.paragraphs(in: projected)
        let delta = after.count - before.count
        let start = range.location
        let end = range.location + range.length
        let unchanged = ProposalDiff.unchangedLines(original: original, candidate: candidate)
        return formal.compactMap { assignment in
            guard let paragraph = before.first(where: { $0.index == assignment.paragraphIndex }) else { return nil }
            let paragraphEnd = NSMaxRange(paragraph.utf16Range)
            let target: FountainParagraphSnapshot?
            if paragraph.utf16Range.length > 0 && paragraphEnd <= start {
                target = after.first { $0.index == paragraph.index }
            } else if paragraph.utf16Range.location >= end {
                target = after.first { $0.index == paragraph.index + delta }
            } else if paragraph.utf16Range.location >= start,
                      let offset = unchanged[paragraph.utf16Range.location - start] {
                target = after.first { $0.utf16Range.location == start + offset }
            } else {
                return nil
            }
            guard let target, target.trimmedText == paragraph.trimmedText else { return nil }
            var moved = assignment
            moved.paragraphIndex = target.index
            return moved
        }
    }

    /// The formal document's own element choices inside the captured range,
    /// as offsets from its start. `formal` must belong to the baseline text.
    func originalElements(_ formal: [ScreenplayParagraphElementAssignment]) -> [ProposalElementChoice] {
        let baseline = prefix + original + suffix
        let paragraphs = FountainParser.paragraphs(in: baseline)
        let end = range.location + range.length
        return formal.compactMap { assignment -> ProposalElementChoice? in
            guard let paragraph = paragraphs.first(where: { $0.index == assignment.paragraphIndex }),
                  paragraph.utf16Range.length > 0,
                  paragraph.utf16Range.location >= range.location,
                  paragraph.utf16Range.location < end else { return nil }
            return ProposalElementChoice(offset: paragraph.utf16Range.location - range.location,
                                         elementStyleID: assignment.elementStyleID)
        }.sorted { $0.offset < $1.offset }
    }

    /// Projection assignments with the candidate window's element choices
    /// replaced by `choices`, offsets into `candidate`. Outside the window
    /// nothing changes. Used to reopen a trial with the author's own choices.
    @MainActor
    func assignments(_ projected: [ScreenplayParagraphElementAssignment],
                     replacingWindowWith choices: [ProposalElementChoice],
                     candidate: String) -> [ScreenplayParagraphElementAssignment] {
        let text = text(candidate: candidate)
        let window = window(in: text)
        let paragraphs = FountainParser.paragraphs(in: text)
        // An empty window starts on the suffix's first line; that one stays formal.
        func inWindow(_ paragraph: FountainParagraphSnapshot) -> Bool {
            paragraph.utf16Range.location >= window.location
                && paragraph.utf16Range.location < NSMaxRange(window)
        }
        let windowIndices = Set(paragraphs.filter(inWindow).map(\.index))
        var result = projected.filter { !windowIndices.contains($0.paragraphIndex) }
        for choice in choices {
            guard let paragraph = paragraphs.first(where: { $0.utf16Range.location == window.location + choice.offset }),
                  paragraph.utf16Range.length > 0, inWindow(paragraph) else { continue }
            result.append(ScreenplayParagraphElementAssignment(paragraphIndex: paragraph.index,
                elementStyleID: choice.elementStyleID,
                textFingerprint: paragraph.trimmedText))
        }
        return result.sorted { $0.paragraphIndex < $1.paragraphIndex }
    }

    /// Element choices the author made inside the candidate window, as
    /// offsets from the window start. They travel with an adopted candidate.
    func explicitElements(in projected: String,
                          assignments: [ScreenplayParagraphElementAssignment]) -> [ProposalElementChoice] {
        let window = window(in: projected)
        let paragraphs = FountainParser.paragraphs(in: projected)
        return assignments.compactMap { assignment in
            guard let paragraph = paragraphs.first(where: { $0.index == assignment.paragraphIndex }),
                  paragraph.utf16Range.length > 0,
                  paragraph.utf16Range.location >= window.location,
                  paragraph.utf16Range.location < NSMaxRange(window) else { return nil }
            return ProposalElementChoice(offset: paragraph.utf16Range.location - window.location,
                                         elementStyleID: assignment.elementStyleID)
        }
    }
}

/// An element the author chose for one paragraph of a candidate. `offset` is
/// the paragraph's start, in UTF-16, from the start of the candidate text.
nonisolated struct ProposalElementChoice: Codable, Hashable, Sendable {
    let offset: Int
    let elementStyleID: String

    /// The same choices on a rewritten candidate. Only lines that survive
    /// unchanged keep their element; a choice on a changed line is dropped
    /// rather than guessed onto a neighbour.
    static func carried(_ choices: [ProposalElementChoice], from old: String,
                        to new: String) -> [ProposalElementChoice] {
        if old.utf16.elementsEqual(new.utf16) { return choices }
        let unchanged = ProposalDiff.unchangedLines(original: old, candidate: new)
        return choices.compactMap { choice in
            unchanged[choice.offset].map { ProposalElementChoice(offset: $0, elementStyleID: choice.elementStyleID) }
        }
    }
}

/// A contiguous group of changed lines. Ranges are UTF-16 offsets in the
/// formal excerpt and in the candidate respectively.
nonisolated struct ProposalHunk: Equatable, Identifiable, Sendable {
    let id: Int
    let originalRange: NSRange
    let candidateRange: NSRange

    var isPureDeletion: Bool { candidateRange.length == 0 }
}

/// Local, deterministic line diff. It locates changes; it never judges them.
nonisolated enum ProposalDiff {
    static func lines(_ text: String) -> [String] {
        let value = text as NSString
        var result: [String] = []
        var location = 0
        while location < value.length {
            let line = value.lineRange(for: NSRange(location: location, length: 0))
            guard line.length > 0 else { break }
            result.append(value.substring(with: line))
            location = NSMaxRange(line)
        }
        return result
    }

    static func hunks(original: String, candidate: String) -> [ProposalHunk] {
        let old = lines(original)
        let new = lines(candidate)
        let difference = new.difference(from: old)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var hunks: [ProposalHunk] = []
        var i = 0, j = 0
        var oldOffset = 0, newOffset = 0
        while i < old.count || j < new.count {
            if i < old.count, j < new.count, !removed.contains(i), !inserted.contains(j) {
                oldOffset += old[i].utf16.count
                newOffset += new[j].utf16.count
                i += 1; j += 1
                continue
            }
            let oldStart = oldOffset, newStart = newOffset
            while i < old.count, removed.contains(i) { oldOffset += old[i].utf16.count; i += 1 }
            while j < new.count, inserted.contains(j) { newOffset += new[j].utf16.count; j += 1 }
            if oldOffset == oldStart && newOffset == newStart {
                // Defensive: an unmatched tail line that the difference did
                // not mark. Treat it as changed rather than looping forever.
                if i < old.count { oldOffset += old[i].utf16.count; i += 1 }
                if j < new.count { newOffset += new[j].utf16.count; j += 1 }
            }
            hunks.append(ProposalHunk(id: hunks.count,
                originalRange: NSRange(location: oldStart, length: oldOffset - oldStart),
                candidateRange: NSRange(location: newStart, length: newOffset - newStart)))
        }
        return hunks
    }

    /// The hunk containing a candidate offset. A caret on a deletion point or
    /// just after a changed block still finds that block.
    static func hunk(at offset: Int, in hunks: [ProposalHunk]) -> ProposalHunk? {
        hunks.first { offset >= $0.candidateRange.location && offset < NSMaxRange($0.candidateRange) }
            ?? hunks.first { offset == NSMaxRange($0.candidateRange) }
    }

    /// The formal excerpt with only one hunk applied. Everything else stays
    /// exactly as the author wrote it.
    static func keepingOnly(_ hunk: ProposalHunk, original: String, candidate: String) -> String {
        let old = original as NSString
        let new = candidate as NSString
        return old.replacingCharacters(in: hunk.originalRange, with: new.substring(with: hunk.candidateRange))
    }

    /// Element choices for `keepingOnly`: the formal elements around the hunk
    /// stay where they were, and the hunk's own lines bring the elements the
    /// author gave them on the trial paper.
    static func keepingOnlyElements(_ hunk: ProposalHunk, original: [ProposalElementChoice],
                                    candidate: [ProposalElementChoice]) -> [ProposalElementChoice] {
        let oldEnd = NSMaxRange(hunk.originalRange)
        let shift = hunk.candidateRange.length - hunk.originalRange.length
        let before = original.filter { $0.offset < hunk.originalRange.location }
        let kept = candidate.filter {
            $0.offset >= hunk.candidateRange.location && $0.offset < NSMaxRange(hunk.candidateRange)
        }.map {
            ProposalElementChoice(offset: $0.offset - hunk.candidateRange.location + hunk.originalRange.location,
                                  elementStyleID: $0.elementStyleID)
        }
        let after = original.filter { $0.offset >= oldEnd }.map {
            ProposalElementChoice(offset: $0.offset + shift, elementStyleID: $0.elementStyleID)
        }
        return before + kept + after
    }

    /// Start offsets of lines in `original` that appear unchanged in
    /// `candidate`, mapped to their start offsets there. Lines are compared
    /// without their terminators and after the editor's own cue-marker
    /// cleanup, so a normalized `@NAME` line is still the same line.
    static func unchangedLines(original: String, candidate: String) -> [Int: Int] {
        let old = lines(original)
        let new = lines(candidate)
        let key: (String) -> String = {
            FountainParser.finalDraftEditorText($0.trimmingCharacters(in: .newlines))
        }
        let difference = new.map(key).difference(from: old.map(key))
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var result: [Int: Int] = [:]
        var i = 0, j = 0
        var oldOffset = 0, newOffset = 0
        while i < old.count && j < new.count {
            if removed.contains(i) { oldOffset += old[i].utf16.count; i += 1; continue }
            if inserted.contains(j) { newOffset += new[j].utf16.count; j += 1; continue }
            result[oldOffset] = newOffset
            oldOffset += old[i].utf16.count
            newOffset += new[j].utf16.count
            i += 1; j += 1
        }
        return result
    }
}
