import Foundation

/// The 正文 page's desk: the ledger on the left, the episode's beat bar over
/// the paper, the line checks and the 本集自检 on the right. The checks are
/// counted by rule; the ledger update and the capsules go to the model only
/// when the author clicks, and what they put on the paper is one undo step.
extension ScreenplayPlanningController {
    var desk: ScriptDeskSession { ScriptDeskSession.shared(for: session.project.id) }

    var deskEpisode: Int { session.project.currentEpisode?.ordinal ?? 1 }

    /// The paper's paragraphs as the paper shows them.
    func deskParagraphs(of text: String) -> [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: text, assignments: session.paragraphAssignments,
                                             styles: session.workspace.elementStyles)
    }

    /// Every line issue on the paper, the ledger's gone props among them.
    func deskIssues(in text: String) -> (issues: [ScriptLineIssue], paragraphs: [ScreenplayResolvedParagraph]) {
        let paragraphs = deskParagraphs(of: text)
        let issues = ScriptLineChecks.issues(in: text, paragraphs: paragraphs,
                                             gone: desk.ledger.gone(before: deskEpisode),
                                             departed: desk.ledger.departed(before: deskEpisode))
        return (issues, paragraphs)
    }

    /// The scene the caret is in: from its heading to the next one, as the
    /// paper has it now. Scene 0 is what comes before the first heading.
    func deskScene() throws -> (scene: ScriptLedgerScene, range: NSRange) {
        guard session.isCurrentDocument else { throw WorkbenchError.message("先在正文页打开要记账的那一集。") }
        let text = session.editor.flushEditing() ?? session.text
        let length = text.utf16.count
        let selection = session.selection
        let caret = selection.location == NSNotFound ? 0 : min(max(0, selection.location), length)
        let headings = deskParagraphs(of: text).filter { $0.type == .sceneHeading && !$0.text.isEmpty }
            .map(\.range.location)
        let index = headings.lastIndex { $0 <= caret }
        let start = index.map { headings[$0] } ?? 0
        let end = headings.first { $0 > caret } ?? length
        let range = NSRange(location: start, length: max(0, end - start))
        let body = (text as NSString).substring(with: range)
        return (ScriptLedgerScene(episode: deskEpisode, scene: index.map { $0 + 1 } ?? 0, text: body), range)
    }

    /// 更新账本: the scene at the caret read for what changed in it.
    func updateLedger(settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        do {
            let scene = try deskScene().scene
            let frame = self.frame.materialText
            desk.updateLedger(scene, frame: frame.isEmpty ? nil : frame, people: castNames(), settings: settings)
        } catch {
            desk.reportError(error.localizedDescription)
        }
    }

    /// Asks for capsules: replacement lines for a line the camera cannot
    /// see, or one action line between two speeches, which goes on the paper
    /// at once (⌘Z takes it away).
    func craft(_ issue: ScriptLineIssue, settings: AISettingsStore) {
        guard issue.kind == .innerLife || issue.kind == .bareExchange, flushTextEdits() else { return }
        let text = session.editor.flushEditing() ?? session.text
        let value = text as NSString
        let job: ScriptLineCraftRequest.Job = issue.kind == .innerLife ? .replace : .insert
        let split = job == .replace ? issue.paragraphRange : (issue.insertAfter ?? issue.paragraphRange)
        let beforeEnd = job == .replace ? split.location : NSMaxRange(split)
        let afterStart = job == .replace ? NSMaxRange(split) : issue.paragraphRange.location
        guard NSMaxRange(issue.paragraphRange) <= value.length, beforeEnd <= value.length, afterStart <= value.length else { return }
        let request = ScriptLineCraftRequest(job: job, issueID: issue.id, line: issue.paragraphText,
                                             before: value.substring(to: beforeEnd),
                                             after: value.substring(from: afterStart))
        let frame = self.frame.materialText
        desk.craft(request, frame: frame.isEmpty ? nil : frame, people: castNames(), settings: settings) { [weak self] options in
            guard job == .insert, let self, let line = options.first else { return }
            if let problem = self.apply(line, to: issue) { self.desk.reportError(problem) }
        }
    }

    /// A capsule put on the paper: the line replaced, or the action inserted
    /// after the speech. Only while the paper still has the words it was
    /// asked about; nil once it is on the paper, otherwise what to tell the author.
    @discardableResult
    func apply(_ option: ScriptLineOption, to asked: ScriptLineIssue) -> String? {
        guard session.isCurrentDocument else { return "这一集已经不在纸面上了。" }
        let text = session.editor.flushEditing() ?? session.text
        // Words written above it since it was asked about only move it.
        let issue = deskIssues(in: text).issues.first { $0.id == asked.id } ?? asked
        let value = text as NSString
        let editor = session.editor
        switch issue.kind {
        case .innerLife:
            let range = issue.paragraphRange
            guard NSMaxRange(range) <= value.length, value.substring(with: range) == issue.paragraphText else {
                return "这一行改过了，胶囊没有用上；再检查一次。"
            }
            let mark = issue.paragraphText.hasPrefix("△") ? "△" : ""
            guard editor.replace([ScreenplayTextReplacement(range: range, replacement: mark + option.text)],
                                 actionName: "换成拍得到的动作") else { return "纸面现在不能编辑。" }
        case .bareExchange:
            guard let after = issue.insertAfter, NSMaxRange(after) <= value.length,
                  NSMaxRange(issue.paragraphRange) <= value.length,
                  value.substring(with: issue.paragraphRange) == issue.paragraphText else {
                return "这两段对白改过了，没有插入；再检查一次。"
            }
            let usesMark = deskParagraphs(of: text).contains { $0.type == .action && $0.text.hasPrefix("△") }
            guard editor.insertParagraph((usesMark ? "△" : "") + option.text, element: .action,
                                         afterParagraphAt: after.location, actionName: "补一行动作") else {
                return "纸面现在不能编辑。"
            }
        case .longLine, .continuity:
            return nil
        }
        desk.dropOptions(asked.id)
        editor.focusEditor()
        return nil
    }

    // MARK: 接着写（停笔代选）

    /// Where 接着写 picks up: after the paragraph the caret is in, with the
    /// outline beat of the caret's page and the one after it.
    func continuePoint() throws -> ScriptContinuePoint {
        guard session.isCurrentDocument else { throw WorkbenchError.message("先在正文页打开要写的那一集。") }
        let text = session.editor.flushEditing() ?? session.text
        let value = text as NSString
        let selection = session.selection
        let caret = selection.location == NSNotFound ? value.length : min(max(0, NSMaxRange(selection)), value.length)
        let paragraphs = deskParagraphs(of: text)
        let anchor = paragraphs.last { $0.range.location <= caret }
        let content = anchor.map { ScriptLineChecks.contentRange(of: $0, in: value) } ?? NSRange(location: 0, length: 0)
        let beforeEnd = NSMaxRange(content)
        let afterStart = anchor.map { min(NSMaxRange($0.range), value.length) } ?? value.length
        var beat: String?
        var nextBeat: String?
        var titles: [String] = []
        if let found = deskBeats() {
            let page = Double(session.editor.currentPage)
            let byID = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            func words(_ id: UUID, _ title: String) -> String {
                let body = byID[id]?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return body.isEmpty ? title : title + "：" + body
            }
            titles = found.beats.map(\.title)
            let index = found.beats.lastIndex { page >= $0.start.rounded(.down) } ?? 0
            let here = found.beats[index]
            beat = words(here.id, here.title)
            if index + 1 < found.beats.count {
                let next = found.beats[index + 1]
                nextBeat = words(next.id, next.title)
            }
        }
        return ScriptContinuePoint(
            episode: deskEpisode, anchor: content.location, anchorText: value.substring(with: content),
            before: value.substring(to: beforeEnd), after: value.substring(from: afterStart),
            beat: beat, nextBeat: nextBeat, beats: titles,
            marksAction: paragraphs.contains { $0.type == .action && $0.text.hasPrefix("△") })
    }

    /// 接着写: three 走向 for where the caret is.
    func askDirections(settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        do {
            let point = try continuePoint()
            let frame = self.frame.materialText
            desk.askDirections(point, frame: frame.isEmpty ? nil : frame, people: castNames(), settings: settings)
        } catch {
            desk.reportError(error.localizedDescription)
        }
    }

    /// 按这个写: the lines of the 走向 the author picked.
    func writeDraft(_ direction: ScriptDirection, settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        let frame = self.frame.materialText
        desk.write(direction, frame: frame.isEmpty ? nil : frame, people: castNames(), settings: settings)
    }

    /// 上纸: the draft after the paragraph it was written from, in one undo
    /// step — only while everything above that point is as it was. nil once
    /// it is on the paper, otherwise what to tell the author.
    @discardableResult
    func placeDraft() -> String? {
        guard let draft = desk.draft, let point = desk.point else { return nil }
        guard session.isCurrentDocument, deskEpisode == point.episode else { return "这一集已经不在纸面上了。" }
        let text = session.editor.flushEditing() ?? session.text
        let value = text as NSString
        let length = (point.before as NSString).length
        guard value.length >= length, value.substring(to: length) == point.before else {
            return "光标前的正文在这之间改过了，这几行没有上纸；再点一次「接着写」。"
        }
        let lines = draft.lines.map { line in
            (text: (line.element == .action && point.marksAction ? "△" : "") + line.text, element: line.element)
        }
        guard session.editor.insertParagraphs(lines, afterParagraphAt: point.anchor, actionName: "接着写") else {
            return "纸面现在不能编辑。"
        }
        desk.noteTaken(draft.direction, episode: point.episode)
        session.editor.focusEditor()
        return nil
    }

    // MARK: 核对这一场

    /// 核对这一场: the scene at the caret against the ledger.
    func checkScene(settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        do {
            let found = try deskScene()
            let text = session.editor.flushEditing() ?? session.text
            let before = (text as NSString).substring(to: min(found.range.location, (text as NSString).length))
            let frame = self.frame.materialText
            desk.checkScene(found.scene, before: before, frame: frame.isEmpty ? nil : frame, people: castNames(),
                            settings: settings)
        } catch {
            desk.reportError(error.localizedDescription)
        }
    }

    /// The paragraph a finding's words are in, as the paper has it now.
    private func paragraph(of finding: ScriptSceneFinding, in text: String) -> (range: NSRange, type: FountainElementType)? {
        let value = text as NSString
        let quote = ScriptDeskService.squeezed(finding.quote)
        for paragraph in deskParagraphs(of: text) where !paragraph.text.isEmpty {
            let content = ScriptLineChecks.contentRange(of: paragraph, in: value)
            if ScriptDeskService.squeezed(value.substring(with: content)).contains(quote) { return (content, paragraph.type) }
        }
        return nil
    }

    /// 找到它: the finding's words selected on the paper. nil once found.
    func locate(_ finding: ScriptSceneFinding) -> String? {
        guard session.isCurrentDocument else { return "这一集已经不在纸面上了。" }
        let text = session.editor.flushEditing() ?? session.text
        let exact = (text as NSString).range(of: finding.quote)
        if exact.location != NSNotFound {
            session.editor.selectRange(exact)
        } else if let found = paragraph(of: finding, in: text) {
            session.editor.selectRange(found.range)
        } else {
            return "正文已改，找不到这句。"
        }
        session.editor.focusEditor()
        return nil
    }

    /// 给几个改法: rewrites of only the paragraph a finding is in.
    func repair(_ finding: ScriptSceneFinding, settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        let text = session.editor.flushEditing() ?? session.text
        guard let found = paragraph(of: finding, in: text) else {
            desk.reportError("正文已改，找不到这句。")
            return
        }
        let spoken = [.dialogue, .dualDialogue, .parenthetical].contains(found.type)
        guard spoken || found.type == .action || found.type == .general else {
            desk.reportError("这一句在人物名或场景标题里，没法只改这一段。")
            return
        }
        let value = text as NSString
        let problem = finding.why + (finding.fact.map { "（对不上的是：\($0)）" } ?? "")
        let request = ScriptLineCraftRequest(job: .repair, issueID: "finding:\(finding.id.uuidString)",
                                             line: value.substring(with: found.range),
                                             before: value.substring(to: found.range.location),
                                             after: value.substring(from: NSMaxRange(found.range)),
                                             problem: problem, spoken: spoken)
        let frame = self.frame.materialText
        desk.craft(request, frame: frame.isEmpty ? nil : frame, people: castNames(), settings: settings)
    }

    /// One of the 改法 in place of the paragraph it was asked for, while
    /// that paragraph still reads the same. One undo step.
    @discardableResult
    func applyRepair(_ option: ScriptLineOption, to finding: ScriptSceneFinding) -> String? {
        guard session.isCurrentDocument else { return "这一集已经不在纸面上了。" }
        let issueID = "finding:\(finding.id.uuidString)"
        guard let asked = desk.repairing[issueID] else { return nil }
        let text = session.editor.flushEditing() ?? session.text
        let value = text as NSString
        let range = value.range(of: asked)
        guard range.location != NSNotFound, !asked.isEmpty else {
            return "这一段改过了，没有换上；再核对一次。"
        }
        let mark = asked.hasPrefix("△") ? "△" : ""
        guard session.editor.replace([ScreenplayTextReplacement(range: range, replacement: mark + option.text)],
                                     actionName: "改这一段") else { return "纸面现在不能编辑。" }
        desk.dropFinding(finding.id)
        session.editor.focusEditor()
        return nil
    }

    /// The beat bar: the cards of the episode's first outline row with cards,
    /// in page order.
    func deskBeats() -> (lane: String, beats: [(id: UUID, title: String, start: Double, end: Double)])? {
        let episode = deskEpisode
        let byID = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for lane in plan.lanes {
            let beats = plan.slots(episode: episode, lane: lane.id).compactMap { slot -> (id: UUID, title: String, start: Double, end: Double)? in
                guard let beat = byID[slot.beatID] else { return nil }
                let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = beat.body.split(separator: "\n").first.map(String.init) ?? ""
                return (slot.beatID, title.isEmpty ? fallback : title, slot.start, slot.end)
            }
            if !beats.isEmpty { return (lane.title, beats) }
        }
        return nil
    }

    /// The caret to the top of the page a beat starts on.
    func showPage(_ page: Double) {
        let slices = session.editor.pageSlices
        guard !slices.isEmpty else { return }
        let index = min(max(0, Int(page.rounded(.down)) - 1), slices.count - 1)
        session.editor.selectRange(NSRange(location: slices[index].range.location, length: 0))
        session.editor.focusEditor()
    }
}
