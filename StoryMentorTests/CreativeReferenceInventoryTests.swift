import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeReferenceInventoryTests {
    @Test func manifestEntriesAreNotPresentedAsReadAndActualUnicodeWindowsSurvive() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "当前集", text:
            String(repeating: "雨声👩🏽‍⚕️。\n", count: 1_000) + "她把钥匙放下。" + String(repeating: "灯灭了。\n", count: 1_000))
        let adjacent = CreativeDocumentSnapshot(documentID: UUID(), title: "相邻集", text: "雨停。")
        let unread = CreativeDocumentSnapshot(documentID: UUID(), title: "遥远一集", text: "毫不相关的糕点。")
        let range = (source.text as NSString).range(of: "她把钥匙放下。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "压缩这句动作。",
            scope: [.init(documentID: source.documentID, range: .init(range))])
        let packet = try CreativeWritingContextBuilder.make(intent: intent,
            sources: [source, adjacent, unread], conversation: [], currentProposal: nil)
        let inventory = try CreativeReferenceInventory(input: packet.input, requestIntent: intent)
        let target = try #require(inventory.entries.first { $0.id == "manuscript:\(source.documentID)" })
        let omitted = try #require(inventory.entries.first { $0.id == "manuscript:\(unread.documentID)" })
        #expect(target.coverage == .excerpt)
        #expect(omitted.coverage == .notProvided)
        #expect(omitted.parts.isEmpty)
        for part in target.parts {
            let actualRange = try #require(part.sourceRange)
            #expect((source.text as NSString).substring(with: actualRange.nsRange).utf16.elementsEqual(part.text.utf16))
        }
        #expect(inventory.entries.first { $0.id == "manuscript:\(adjacent.documentID)" }?.coverage == .full)
    }

    @Test func materialReceiptsDistinguishBudgetOmissionsAndUnusedOtherEpisodes() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她关门。")
        let material = CreativeStoryMaterial(id: UUID(), group: .premise, kind: "前提", title: "夜雨",
            status: .current, text: "她正试图离开。")
        let oversized = CreativeStoryMaterial(id: UUID(), group: .world, kind: "规则", title: "巨大规则",
            status: .current, text: String(repeating: "甲", count: 33_000))
        let unused = CreativeStoryMaterial(id: UUID(), group: .episodes, kind: "分集梗概", title: "远方草原",
            status: .reference, text: "骏马奔驰。", episode: 9)
        let intent = makeIntent(source, materials: [material, oversized, unused])
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source], conversation: [], currentProposal: nil)
        let inventory = try CreativeReferenceInventory(input: packet.input, requestIntent: intent)
        let provided = try #require(inventory.entries.first { $0.id == "material:\(material.id)" })
        #expect(provided.coverage == .full)
        #expect(provided.parts.first?.text == material.text)
        let omitted = try #require(inventory.entries.first { $0.id == "material:\(oversized.id)" })
        #expect(omitted.coverage == .notProvided)
        #expect(omitted.detail.contains("篇幅"))
        #expect(omitted.parts.isEmpty)
        let reference = try #require(inventory.entries.first { $0.id == "material:\(unused.id)" })
        #expect(reference.coverage == .notProvided)
        #expect(reference.detail.contains("相关性"))
    }

    @Test func sameTitleCardsKeepTheirOwnOmissionReasons() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她关门。")
        let empty = CreativeEpisodePlan.Card(id: UUID(), title: "同名场景", text: "", pages: "1–2")
        let tooLong = CreativeEpisodePlan.Card(id: UUID(), title: "同名场景", text: String(repeating: "乙", count: 12_100), pages: "2–3")
        let full = CreativeEpisodePlan.Card(id: UUID(), title: "行动", text: "她把门锁上。", pages: "3–4")
        let plan = CreativeEpisodePlan(episode: 1,
            lanes: [.init(title: "主线", level: 1, cards: [empty, tooLong, full])],
            otherEpisodes: [.init(episode: 2, titles: ["到达"]), .init(episode: 3, titles: [String(repeating: "丙", count: 4_100)])])
        let intent = makeIntent(source, plan: plan)
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source], conversation: [], currentProposal: nil)
        let inventory = try CreativeReferenceInventory(input: packet.input, requestIntent: intent)
        let blank = try #require(inventory.entries.first { $0.id == "outline:0:\(empty.id)" })
        let limited = try #require(inventory.entries.first { $0.id == "outline:0:\(tooLong.id)" })
        #expect(blank.coverage == .titleOnly)
        #expect(blank.detail.contains("没有正文"))
        #expect(limited.coverage == .titleOnly)
        #expect(limited.detail.contains("篇幅限制"))
        #expect(inventory.entries.first { $0.id == "outline:0:\(full.id)" }?.coverage == .full)
        #expect(inventory.entries.first { $0.id == "other-outline:2" }?.coverage == .titleOnly)
        #expect(inventory.entries.first { $0.id == "other-outline:3" }?.coverage == .notProvided)
    }

    @Test func differentVersionExcerptIsUnknownRatherThanFull() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她关门。")
        let intent = makeIntent(source)
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source], conversation: [], currentProposal: nil)
        var json = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        var excerpts = try #require(json["excerpts"] as? [[String: Any]])
        excerpts[0]["sourceHash"] = "a different version"
        json["excerpts"] = excerpts
        let input = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        let inventory = try CreativeReferenceInventory(input: input, requestIntent: intent)
        let entry = try #require(inventory.entries.first { $0.category == .manuscript })
        #expect(entry.coverage == .unknown)
        #expect(entry.parts.isEmpty)
    }

    @Test func replyCarriesTheActualReceiptAndItRoundTripsWithoutCurrentProjectState() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她关门。")
        let intent = makeIntent(source)
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source], conversation: [], currentProposal: nil)
        let reply = try CreativeWritingService.decode("{\"reply\":\"供你参考\",\"proposal\":null,\"evidence\":[]}",
            packet: packet, requestIntent: intent)
        let receipt = try #require(reply.referenceInventory)
        let restored = try JSONDecoder().decode(CreativeReferenceInventory.self, from: JSONEncoder().encode(receipt))
        #expect(restored == receipt)
        #expect(restored.entries.first?.parts.first?.text == source.text)
    }

    @Test func oldContextRecordsWithoutReceiptRemainReadable() throws {
        let record = CreativeSessionContextRecord(projectID: UUID(), documentID: UUID(), branchID: UUID(),
            candidateRevisionID: nil, requestID: UUID(), createdAt: .now, contextFingerprint: "old",
            evidence: [], coverage: .init(), requestIntent: nil, inheritedReadDocumentIDs: [],
            kind: .discussion, assistantMessageID: UUID(), reply: "旧讨论")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json.removeValue(forKey: "referenceInventory")
        let decoded = try JSONDecoder().decode(CreativeSessionContextRecord.self,
            from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.referenceInventory == nil)
        #expect(decoded.reply == "旧讨论")
    }

    private func makeIntent(_ source: CreativeDocumentSnapshot, materials: [CreativeStoryMaterial] = [],
                            plan: CreativeEpisodePlan? = nil) -> CreativeIntent {
        CreativeIntent(projectID: UUID(), instruction: "改这一句。",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))],
            storyMaterials: materials, episodePlan: plan)
    }
}
