import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct MaterialPlanningTests {
    private func entry(_ area: WorkshopArea, _ title: String) -> ScreenplayBeat {
        ScreenplayBeat(title: title, body: "作者已写的内容。", templateAreaRaw: area.rawValue)
    }

    @Test func referencesRoundTripAndOldPlansStillDecode() throws {
        var plan = ScreenplayStoryPlan()
        let person = entry(.characters, "林舟")
        let event = entry(.events, "林舟交出钥匙")
        plan.beats = [person, event]
        let added0 = plan.addReference(event.id, to: person.id, kind: .character)
        #expect(added0)
        let saved = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(ScreenplayStoryPlan.self, from: saved) == plan)
        var legacy = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        legacy.removeValue(forKey: "materialReferences")
        let old = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.beats == plan.beats)
        #expect(old.materialReferences.isEmpty)
        let merged = old.unioning(plan)
        #expect(merged.materialReferences == plan.materialReferences)
        #expect(merged.unioning(plan).materialReferences.count == 1)
    }

    @Test func referencesRejectInvalidTargetsAndContainmentCyclesButAllowNetworks() {
        var plan = ScreenplayStoryPlan()
        let sequence = entry(.sequence, "营救")
        let scene = entry(.scenes, "潜入")
        let person = entry(.characters, "林舟")
        plan.beats = [sequence, scene, person]
        let added1 = plan.addReference(scene.id, to: scene.id, kind: .reference)
        #expect(!added1)
        let added2 = plan.addReference(scene.id, to: UUID(), kind: .reference)
        #expect(!added2)
        let added3 = plan.addReference(scene.id, to: sequence.id, kind: .character)
        #expect(!added3)
        let added4 = plan.addReference(sequence.id, to: scene.id, kind: .contains)
        #expect(added4)
        let added5 = plan.addReference(scene.id, to: sequence.id, kind: .contains)
        #expect(!added5)
        let added6 = plan.addReference(scene.id, to: person.id, kind: .character)
        #expect(added6)
        let added7 = plan.addReference(scene.id, to: person.id, kind: .character)
        #expect(!added7)
        let added8 = plan.addReference(person.id, to: scene.id, kind: .reference)
        #expect(added8)
        plan.removeBeat(person.id)
        #expect(plan.materialReferences.count == 1)
        #expect(plan.beats.map(\.body) == ["作者已写的内容。", "作者已写的内容。"])
    }

    @Test func actualMaterialPacketUsesIdentityAndSpecificGuidance() throws {
        var plan = ScreenplayStoryPlan()
        let person = entry(.characters, "林舟")
        let scene = entry(.scenes, "潜入")
        plan.beats = [person, scene]
        plan.addReference(scene.id, to: person.id, kind: .character)
        let materials = StoryMaterialCatalog.materials(plan: plan, workshop: nil)
        let request = MaterialWritingRequest(entryID: scene.id, area: .scenes, title: scene.title,
            text: scene.body, scope: .init(kind: .review), instruction: WorkshopArea.scenes.planningReviewInstruction,
            notes: [], conversation: [], currentProposal: nil, materials: materials,
            references: plan.references(for: scene.id))
        let input = try MaterialWritingService.prepare(request).input
        let packet = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        let item = try #require(packet["entry"] as? [String: Any])
        #expect(item["kind"] as? String == "分场")
        #expect((item["fields"] as? [String])?.contains("当前意图与阻力") == true)
        let sent = try #require(packet["storyMaterials"] as? [[String: Any]])
        #expect(sent.count == 1)
        #expect(sent[0]["id"] as? String == person.id.uuidString)
        let links = try #require(packet["links"] as? [[String: Any]])
        #expect(links.count == 1)
        #expect(links[0]["sourceID"] as? String == scene.id.uuidString)
        #expect(links[0]["targetID"] as? String == person.id.uuidString)
    }

    @Test func readonlyReviewDiscardsEvenAModelSuppliedReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let request = MaterialWritingRequest(entryID: UUID(), area: .characters, title: "林舟",
            text: "原文保持不变。", scope: .init(kind: .review), instruction: "", notes: [],
            conversation: [], currentProposal: nil, materials: [])
        let result = try await MaterialWritingService.respond(request, store: store,
            client: PlanningReviewStub(), requestID: UUID())
        #expect(result.proposal == nil)
        #expect(result.reply == "缺少离开家乡的动机。")
    }

    @Test func mindfulPolicyIsFixedInActualSystemMessages() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        for task in [StoryAITask.materialWriting, .creativeWriting, .storyDigest] {
            let prompt = try PromptAssembler.prepare(task: task, input: "{}", store: store)
            let system = prompt.messages.filter { $0.role == "system" }.map(\.content).joined()
            #expect(system.contains(MindfulWritingPolicy.instruction))
            #expect(system.contains("Ellen J. Langer"))
            #expect(system.contains("actively noticing new things"))
            #expect(system.contains("创造新类别"))
            #expect(system.contains("不虚构事实"))
            #expect(system.contains("所有回复必须简洁扼要"))
            #expect(system.contains("每次交付前必须按任务尺度检查"))
            #expect(system.components(separatedBy: MindfulWritingPolicy.instruction).count == 2)
        }
        for task in StoryAITask.allCases where task != .connection {
            #expect(task.instruction.contains(MindfulWritingPolicy.instruction))
        }
    }

    @Test func planningLanesPreserveCustomNamesAndPlacement() {
        var plan = ScreenplayStoryPlan()
        let scene = entry(.scenes, "潜入")
        plan.beats = [scene]
        plan.lanes[0].title = "作者自己的主线"
        plan.place(scene.id, episode: 1, lane: plan.lanes[0].id)
        let placement = plan.timeline
        plan.preparePlanningLanes()
        #expect(plan.lanes[0].title == "作者自己的主线")
        #expect(plan.lanes.contains { $0.title == "序列" })
        #expect(plan.lanes.contains { $0.title == "分场" })
        #expect(plan.timeline == placement)
        let count = plan.lanes.count
        plan.preparePlanningLanes()
        #expect(plan.lanes.count == count)
    }

    @Test func sequenceAndCharacterPromptsAreOptionalAndHaveRealFields() {
        #expect(WorkshopArea.sequence.templateFields.count == 6)
        #expect(!WorkshopArea.sequence.template.contains("\\n"))
        #expect(WorkshopArea.characters.planningModules.count == 5)
        #expect(WorkshopArea.characters.template.contains("坚守、堕落或未变"))
        #expect(!WorkshopArea.legacyAnalysisAreas.contains(.sequence))
        #expect(!WorkshopArea.sequence.craftFocus.isEmpty)
    }

    @Test func importedPlanningHeadingsKeepTheirSpecificTypes() {
        let plan = ScriptMaterialImport.plan(text: """
        # 人物关系
        林舟与妹妹互相保护。
        # 冲突设计
        守卫要收回通行证。
        # 信息与伏笔
        观众先看到伪造的印章。
        # 序列
        潜入仓库取得账本。
        # 分场
        林舟递出假通行证。
        """)
        #expect(plan.entries.map(\.area) == [.relationships, .conflict, .information, .sequence, .scenes])
    }
}

private struct PlanningReviewStub: StoryAICompleting {
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        StoryAICompletion(content: #"{"reply":"缺少离开家乡的动机。","proposal":"模型擅自改写的全文。"}"#,
                          usage: .zero, task: task)
    }
}
