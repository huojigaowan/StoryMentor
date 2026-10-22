import Foundation
import Testing
@testable import StoryMentor

struct LibrarySearchIndexTests {
    @Test func simultaneousDifferentWindowScopesCannotReplaceEachOthersResults() async throws {
        let index = LibrarySearchIndex()
        let first = (0..<24).map { value in
            LibrarySearchDocument(id: UUID(), title: "小说 \(value)", text: "同一句查询，一号窗口正文。", updatedAt: .now)
        }
        let second = (0..<24).map { value in
            LibrarySearchDocument(id: UUID(), title: "笔记 \(value)", text: "同一句查询，二号窗口正文。", updatedAt: .now)
        }
        async let firstHits = index.search("同一句查询", documents: first)
        async let secondHits = index.search("同一句查询", documents: second)
        let (a, b) = try await (firstHits, secondHits)
        #expect(Set(a.map(\.id)) == Set(first.map(\.id)))
        #expect(Set(b.map(\.id)) == Set(second.map(\.id)))
    }

    @Test func indexesChineseAndUnicodeThenUpdatesOnlyChangedDocuments() async throws {
        let index = LibrarySearchIndex()
        let first = UUID(), second = UUID()
        let date = Date(timeIntervalSince1970: 100)
        let original = [
            LibrarySearchDocument(id: first, title: "雨夜", text: "雨夜\n她发现抽屉里的蓝色钥匙。👩🏽‍💻", updatedAt: date),
            LibrarySearchDocument(id: second, title: "Café", text: "Café\n另一章", updatedAt: date),
        ]
        try await index.synchronize(original)
        #expect(try await index.search("蓝色钥匙").map(\.id) == [first])
        #expect(try await index.search("CAFE").map(\.id) == [second])
        #expect(try await index.search("👩🏽‍💻").map(\.id) == [first])
        #expect(try await index.search("抽钥").isEmpty)
        let revisions = await index.indexedRevisionCount
        try await index.synchronize(original)
        #expect(await index.indexedRevisionCount == revisions)
        let changed = LibrarySearchDocument(id: first, title: "雨夜", text: "钥匙换成红色。", updatedAt: date.addingTimeInterval(1))
        try await index.synchronize([changed, original[1]])
        #expect(await index.indexedRevisionCount == revisions + 1)
        #expect(try await index.search("蓝色").isEmpty)
        #expect(try await index.search("红色").map(\.id) == [first])
        try await index.synchronize([changed])
        #expect(try await index.search("cafe").isEmpty)
        #expect(await index.indexedDocumentCount == 1)
    }

    @Test func exactMatchingRejectsBigramFalsePositivesAndReturnsSourceOffset() async throws {
        let index = LibrarySearchIndex()
        let id = UUID()
        let text = "👨‍👩‍👧‍👦\n甲乙。乙丙。\n真正的甲乙丙在这里。"
        try await index.synchronize([LibrarySearchDocument(id: id, title: "测试", text: text, updatedAt: .now)])
        let hit = try #require(try await index.search("甲乙丙").first)
        #expect(hit.location == (text as NSString).range(of: "甲乙丙").location)
        #expect(hit.excerpt.contains("真正的甲乙丙"))
        #expect(try await index.search("甲乙丙丁").isEmpty)
    }

    @Test func cancellationDoesNotPublishAResult() async throws {
        let index = LibrarySearchIndex()
        let task = Task {
            await Task.yield()
            return try await index.search("小说")
        }
        task.cancel()
        do { _ = try await task.value; Issue.record("Cancelled search unexpectedly completed") }
        catch is CancellationError { }
    }
}

/// Corpus-scale measurements, separate from ordinary correctness tests. Run
/// optimized with TEST_RUNNER_STORYMENTOR_WORKFLOW_BENCHMARK=1 via xcodebuild.
/// Synthetic prose measures this index workload, not real-library UI latency.
struct LibrarySearchPerformanceTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["STORYMENTOR_WORKFLOW_BENCHMARK"] == "1"

    @Test(.enabled(if: enabled))
    func thousandChineseDocumentsBuildSearchAndUpdateIncrementally() async throws {
        let index = LibrarySearchIndex()
        let date = Date(timeIntervalSince1970: 100)
        let paragraphs = [
            "雨落在书店的招牌上，她推开门，听见风铃响了一声。林舟翻开旧日记，寻找那封信的来历。\n\n",
            "雨落在书店门前的石阶上，他收起纸伞，看见柜台上未寄出的信。渡口的船已经离开。\n\n",
            "雨落在书店窗边，远处列车穿过山谷。她把地图铺开，决定天亮后沿河岸去找那个人。\n\n",
            "雨落在书店后院，孩子举起一把生锈的钥匙。老人没有回答，只把灯移到了相册旁边。\n\n"
        ]
        func marker(_ number: Int) -> String { "馆藏线索第" + String(format: "%04d", number) + "号终" }
        var documents: [LibrarySearchDocument] = []
        documents.reserveCapacity(1_000)
        for number in 0..<1_000 {
            let title = "第\(number + 1)章 · 雨城档案"
            let heading = "# " + title + "\n\n"
            let clue = "\n" + marker(number) + "\n"
            // These fixtures contain BMP characters, so prefix counts also
            // equal UTF-16 lengths; every manuscript has exactly 3,000 units.
            let repeated = String(repeating: paragraphs[number % paragraphs.count], count: 100)
            let body = heading + String(repeated.prefix(1_500)) + clue
                + String(repeated.prefix(3_000 - heading.utf16.count - 1_500 - clue.utf16.count))
            documents.append(.init(id: UUID(), title: title, text: body, updatedAt: date))
        }
        let total = documents.reduce(0) { $0 + $1.text.utf16.count }
        #expect(documents.count == 1_000)
        #expect(total == 3_000_000)
        let clock = ContinuousClock()
        let coldStart = clock.now
        try await index.synchronize(documents)
        let cold = Self.milliseconds(coldStart.duration(to: clock.now))
        #expect(await index.indexedDocumentCount == 1_000)
        let initialRevisions = await index.indexedRevisionCount
        #expect(initialRevisions == 1_000)

        var warm: [Double] = []
        for iteration in 0..<20 {
            let number = (iteration * 47 + 17) % documents.count
            let query = marker(number)
            let start = clock.now
            // Use the same atomic API as the UI, including validation of the
            // unchanged corpus, rather than reporting bare postings lookup.
            let hits = try await index.search(query, documents: documents)
            warm.append(Self.milliseconds(start.duration(to: clock.now)))
            #expect(hits.map(\.id) == [documents[number].id])
            #expect(hits.first?.location == (documents[number].text as NSString).range(of: query).location)
            #expect(hits.first?.excerpt.contains(query) == true)
        }
        #expect(await index.indexedRevisionCount == initialRevisions)
        let all = try await index.search("雨落在书店", limit: Int.max)
        #expect(Set(all.map(\.id)) == Set(documents.map(\.id)))

        let changedNumber = 777
        let previous = documents[changedNumber]
        let oldMarker = marker(changedNumber)
        let newMarker = oldMarker.replacingOccurrences(of: "馆藏", with: "修订")
        documents[changedNumber] = .init(id: previous.id, title: previous.title,
            text: previous.text.replacingOccurrences(of: oldMarker, with: newMarker), updatedAt: date.addingTimeInterval(1))
        let updateStart = clock.now
        let updatedHits = try await index.search(newMarker, documents: documents)
        let incremental = Self.milliseconds(updateStart.duration(to: clock.now))
        #expect(updatedHits.map(\.id) == [previous.id])
        #expect(updatedHits.first?.location == (documents[changedNumber].text as NSString).range(of: newMarker).location)
        #expect(try await index.search(oldMarker).isEmpty)
        #expect(await index.indexedRevisionCount == initialRevisions + 1)
        #expect(await index.indexedDocumentCount == 1_000)

        let sorted = warm.sorted()
        let median = (sorted[9] + sorted[10]) / 2
        let p95 = sorted[18]
        print("BENCH library-search corpus: \(documents.count) synthetic Chinese documents, \(total) initial UTF16 units")
        print("BENCH library-search cold index: \(String(format: "%.2f", cold)) ms")
        print("BENCH library-search warm corpus-validation+query: median \(String(format: "%.2f", median)) ms, p95 \(String(format: "%.2f", p95)) ms, samples \(warm.count)")
        print("BENCH library-search single-document-update+query: \(String(format: "%.2f", incremental)) ms, indexed revisions +1")
    }

    nonisolated private static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000 + Double(duration.components.attoseconds) / 1e15
    }
}
