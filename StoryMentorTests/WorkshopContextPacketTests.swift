import Foundation
import Testing
@testable import StoryMentor

struct WorkshopContextPacketTests {
    private func document(_ cards: [WorkshopCard]) -> StoryWorkshop {
        StoryWorkshop(projectID: UUID(), cards: cards, spec: SeriesPlanSpec(episodeCount: 3, ending: ""))
    }

    @Test func targetDraftIsCompleteAndUnrelatedCardsAreOmitted() {
        var target = WorkshopCard(area: .characters, title: "主角")
        target.draft = String(repeating: "目标草稿", count: 100)
        var unrelated = (0..<150).map { index in
            var card = WorkshopCard(area: .events, title: "无关\(index)")
            card.draft = "无关内容\(index)"
            return card
        }
        unrelated.append(target)
        let packet = WorkshopContextSelector.make(document: document(unrelated), plan: nil, targetIDs: [target.id])
        #expect(packet.text.contains(target.draft))
        #expect(packet.sentCharacters < packet.sourceCharacters)
        #expect(packet.includedCardIDs.contains(target.id))
        #expect(packet.text.contains("省略的活动卡片清单"))
    }

    @Test func lockedAndArchivedPolicyIsPreserved() {
        var locked = WorkshopCard(area: .rule, title: "锁定规则")
        locked.draft = "规则草稿"
        let lock = WorkshopLockVersion(id: UUID(), number: 1, title: locked.title, text: "锁定规则全文", episodeOrdinal: 1,
                                       dependencyHash: "", contentHash: "", createdAt: .now)
        locked.versions = [lock]; locked.activeLockID = lock.id
        var archived = WorkshopCard(area: .events, title: "历史")
        archived.archived = true; archived.draft = "不应进入"
        let packet = WorkshopContextSelector.make(document: document([locked, archived]), plan: nil, targetIDs: [])
        #expect(packet.text.contains("锁定规则全文"))
        #expect(!packet.text.contains("不应进入"))
        #expect(!packet.includedCardIDs.contains(archived.id))
    }

    @Test func globalDirectionUsesBroadScopeAndFinalReviewIncludesAll() {
        var direction = WorkshopCard(area: .premise, title: "前提")
        direction.draft = "改变全局"
        var other = WorkshopCard(area: .events, title: "后续")
        other.draft = "事件"
        let document = document([direction, other])
        let broad = WorkshopContextSelector.make(document: document, plan: nil, targetIDs: [direction.id])
        #expect(broad.broadScope)
        #expect(broad.includedCardIDs.contains(other.id))
        let final = WorkshopContextSelector.make(document: document, plan: nil, targetIDs: [], finalReview: true)
        #expect(final.includedCardIDs == Set([direction.id, other.id]))
    }

    @Test func packetIsDeterministic() {
        var a = WorkshopCard(area: .characters, title: "甲"); a.draft = "人物"
        var b = WorkshopCard(area: .location, title: "地点"); b.draft = "空间"
        let document = document([b, a])
        let first = WorkshopContextSelector.make(document: document, plan: nil, targetIDs: [a.id])
        let second = WorkshopContextSelector.make(document: document, plan: nil, targetIDs: [a.id])
        #expect(first.text == second.text)
        #expect(first.fingerprint == second.fingerprint)
    }

    @Test func linkedBeatBodyIsNotReinjectedAndBoardMetadataHasNoDanglingLinks() {
        var target = WorkshopCard(area: .characters, title: "主角（旧名）")
        target.draft = "主角完整人设"
        var omitted = WorkshopCard(area: .events, title: "无关卡")
        omitted.draft = "不应进入上下文"
        var plan = ScreenplayStoryPlan()
        let linked = ScreenplayBeat(title: "关联节拍", body: "不应重复发送的节拍正文", workshopCardID: target.id)
        let free = ScreenplayBeat(title: "自由节拍", body: "自由节拍正文")
        let idea = ScreenplayBeat(title: "没排进时间线", body: "头脑风暴不应进入上下文")
        plan.beats = [linked, free, idea]
        plan.place(linked.id, episode: 3, lane: "beats")
        plan.place(free.id, episode: 5, lane: "sequences")
        plan.connect(linked.id, to: free.id)
        plan.connect(free.id, to: idea.id)
        let packet = WorkshopContextSelector.make(document: document([target, omitted]), plan: plan, targetIDs: [target.id])
        #expect(!packet.text.contains("不应重复发送的节拍正文"))
        #expect(packet.text.contains("自由节拍正文"))
        #expect(packet.text.contains("第5集 · 大纲 2 · 第1–1.5页"))
        #expect(packet.text.contains(linked.id.uuidString))
        #expect(packet.text.contains(free.id.uuidString))
        #expect(!packet.text.contains(omitted.draft))
        #expect(!packet.text.contains("头脑风暴不应进入上下文"))
        #expect(!packet.text.contains(idea.id.uuidString))
    }

    @Test func sourceGlobalDirectionDoesNotWidenAnOrdinaryTarget() {
        var premise = WorkshopCard(area: .premise, title: "方向")
        premise.draft = "全剧方向"
        var target = WorkshopCard(area: .characters, title: "人物")
        target.draft = "人物目标"
        var unrelated = WorkshopCard(area: .events, title: "远处事件")
        unrelated.draft = "远处"
        let packet = WorkshopContextSelector.make(document: document([premise, target, unrelated]), plan: nil,
                                                   targetIDs: [target.id], sourceIDs: [premise.id])
        #expect(!packet.broadScope)
        #expect(packet.includedCardIDs.contains(premise.id))
        #expect(!packet.includedCardIDs.contains(unrelated.id))
    }

    @Test func focusTextFindsAnEntityAbsentFromTheOldDraft() {
        var target = WorkshopCard(area: .events, title: "新事件")
        target.draft = "旧稿没有提及人物"
        var person = WorkshopCard(area: .characters, title: "林夏（夏夏）")
        person.draft = "人物身份与动机"
        let packet = WorkshopContextSelector.make(document: document([target, person]), plan: nil,
                                                   targetIDs: [target.id], focusText: "请让夏夏在这一场出现")
        #expect(packet.includedCardIDs.contains(person.id))
        #expect(packet.text.contains(person.draft))
    }

    @Test func syntheticBoardShowsMeaningfulReductionForMinorCharacterRequest() {
        var target = WorkshopCard(area: .characters, title: "小人物")
        target.draft = String(repeating: "目标人物资料。", count: 12)
        var cards = (0..<150).map { index in
            var card = WorkshopCard(area: .events, title: "背景事件\(index)")
            card.draft = String(repeating: "背景内容\(index)。", count: 8)
            return card
        }
        cards.append(target)
        var plan = ScreenplayStoryPlan()
        let linked = ScreenplayBeat(title: "人物节拍", body: String(repeating: "节拍正文。", count: 20), workshopCardID: target.id)
        plan.beats = [linked]
        plan.place(linked.id, episode: 2, lane: "beats")
        let packet = WorkshopContextSelector.make(document: document(cards), plan: plan, targetIDs: [target.id])
        #expect(packet.includedCardIDs == Set([target.id]))
        #expect(packet.sentCharacters * 2 < packet.sourceCharacters)
        #expect(!packet.text.contains("背景内容149"))
    }

    @Test func basisExpansionReachesThroughAlreadyIncludedGlobalAndAliases() {
        var target = WorkshopCard(area: .characters, title: "新名")
        target.draft = "人物改名后仍保留旧名：旧名"
        var global = WorkshopCard(area: .premise, title: "主线")
        global.draft = "主线"
        var ancestor = WorkshopCard(area: .information, title: "间接依据")
        ancestor.draft = "间接依据全文"
        global.links = [.init(sourceID: ancestor.id, role: .basis)]
        target.links = [.init(sourceID: global.id, role: .basis)]
        var aliasUser = WorkshopCard(area: .events, title: "旧名相关事件")
        aliasUser.draft = "旧名再次出现"
        let packet = WorkshopContextSelector.make(document: document([target, global, ancestor, aliasUser]), plan: nil, targetIDs: [target.id])
        #expect(packet.includedCardIDs.contains(ancestor.id))
        #expect(packet.includedCardIDs.contains(aliasUser.id))
        #expect(packet.text.contains("间接依据全文"))
    }
}
