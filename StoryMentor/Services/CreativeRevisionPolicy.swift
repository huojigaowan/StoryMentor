import Foundation

/// Deterministic text/state checks only. No function here certifies story semantics or quality.
nonisolated enum CreativeRevisionPolicy {
    static func validatedRange(_ range: CreativeTextRange, in text: String) throws -> Range<String.Index> {
        let count = text.utf16.count
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= count, range.length <= count - range.location,
              let indices = Range(range.nsRange, in: text),
              NSRange(indices, in: text) == range.nsRange,
              text[..<indices.lowerBound].utf16.count == range.location,
              text[indices].utf16.count == range.length,
              indices.lowerBound == text.endIndex || text.indices.contains(indices.lowerBound),
              indices.upperBound == text.endIndex || text.indices.contains(indices.upperBound) else {
            throw WorkbenchError.message("修改位置不是原稿中的完整字符边界，请重新选择。")
        }
        return indices
    }

    static func protectedSpan(document: CreativeDocumentSnapshot,
                              range: CreativeTextRange) throws -> CreativeProtectedSpan {
        let indices = try validatedRange(range, in: document.text)
        guard range.length > 0 else { throw WorkbenchError.message("保护文字不能为空。") }
        return CreativeProtectedSpan(documentID: document.documentID, range: range,
            contentHash: LockedBundleStore.hash(String(document.text[indices])))
    }

    static func replacementChangeSet(intent: CreativeIntent, sources: [CreativeDocumentSnapshot],
                                     documentID: UUID, range: CreativeTextRange,
                                     replacement: String) throws -> CreativeChangeSet {
        let documents = try documentMap(sources)
        guard let source = documents[documentID] else { throw WorkbenchError.message("找不到本轮原稿快照。") }
        let indices = try validatedRange(range, in: source.text)
        let kind: CreativePatchKind = range.length == 0 ? .insert : (replacement.isEmpty ? .delete : .replace)
        let operation = CreativePatchOperation(documentID: documentID, kind: kind, range: range,
            expectedTextHash: LockedBundleStore.hash(String(source.text[indices])), replacement: replacement)
        let changeSet = CreativeChangeSet(intentID: intent.id, scope: intent.scope,
            readSet: sources.map { .init(documentID: $0.documentID, contentHash: $0.contentHash) },
            operations: [operation])
        _ = try applying(changeSet: changeSet, intent: intent, currentDocuments: sources, allowingUnchanged: true)
        return changeSet
    }

    /// The caller supplies the documents actually sent to the provider. Include write/protection bases too.
    /// This does not assert that the provider understood every supplied document or found every dependency.
    static func restrictingReadSet(_ changeSet: CreativeChangeSet, to documentIDs: Set<UUID>,
                                   intent: CreativeIntent,
                                   sources: [CreativeDocumentSnapshot]) throws -> CreativeChangeSet {
        let documents = try documentMap(sources)
        let required = documentIDs.union(changeSet.operations.map(\.documentID))
            .union(intent.scope.map(\.documentID)).union(intent.protectedSpans.map(\.documentID))
        guard required.isSubset(of: Set(documents.keys)) else {
            throw WorkbenchError.message("读取依据中出现了本轮没有提供的文档。")
        }
        let next = CreativeChangeSet(id: changeSet.id, intentID: changeSet.intentID, scope: changeSet.scope,
            readSet: sources.filter { required.contains($0.documentID) }
                .map { .init(documentID: $0.documentID, contentHash: $0.contentHash) },
            operations: changeSet.operations)
        _ = try applying(changeSet: next, intent: intent, currentDocuments: sources, allowingUnchanged: true)
        return next
    }

    /// Compute all required patch IDs, including cycles, without treating the graph as a semantic proof.
    static func dependencyClosure(selectedIDs: Set<UUID>, in changeSet: CreativeChangeSet) throws -> Set<UUID> {
        let operations = try operationMap(changeSet.operations)
        guard selectedIDs.isSubset(of: Set(operations.keys)) else {
            throw WorkbenchError.message("所选修改已不在这个候选中。")
        }
        var result = selectedIDs
        var pending = Array(selectedIDs)
        while let id = pending.popLast() {
            for required in operations[id]?.requires ?? [] where result.insert(required).inserted {
                pending.append(required)
            }
        }
        return result
    }

    static func applying(changeSet: CreativeChangeSet, intent: CreativeIntent,
                         currentDocuments: [CreativeDocumentSnapshot],
                         allowingUnchanged: Bool = false) throws -> [UUID: String] {
        let documents = try documentMap(currentDocuments)
        try validateIntent(intent, documents: documents)
        guard changeSet.intentID == intent.id, changeSet.scope == intent.scope,
              !changeSet.readSet.isEmpty,
              Set(changeSet.readSet.map(\.documentID)).count == changeSet.readSet.count,
              changeSet.readSetHash == CreativeChangeSet.hashReadSet(changeSet.readSet) else {
            throw WorkbenchError.message("候选的意图、范围或读取记录无效。")
        }
        let readIDs = Set(changeSet.readSet.map(\.documentID))
        guard Set(intent.scope.map(\.documentID)).union(intent.protectedSpans.map(\.documentID)).isSubset(of: readIDs),
              changeSet.readSet.allSatisfy({ documents[$0.documentID]?.contentHash == $0.contentHash }) else {
            throw WorkbenchError.message("本轮读取的原稿已更新或缺失；候选仍保留，请基于新原稿开始一轮试写。")
        }
        _ = try operationMap(changeSet.operations)
        for operation in changeSet.operations {
            guard readIDs.contains(operation.documentID), let document = documents[operation.documentID] else {
                throw WorkbenchError.message("候选尝试修改没有读取的文档。")
            }
            let indices = try validatedRange(operation.range, in: document.text)
            guard LockedBundleStore.hash(String(document.text[indices])) == operation.expectedTextHash else {
                throw WorkbenchError.message("候选对应的原句发生变化，未写入正文。")
            }
            switch operation.kind {
            case .insert:
                guard operation.range.length == 0, allowingUnchanged || !operation.replacement.isEmpty else {
                    throw WorkbenchError.message("插入操作必须指定明确的新增文字。")
                }
            case .replace:
                guard operation.range.length > 0, !operation.replacement.isEmpty else {
                    throw WorkbenchError.message("空白输出不是删除授权；删除必须是明确操作。")
                }
            case .delete:
                guard operation.range.length > 0, operation.replacement.isEmpty else {
                    throw WorkbenchError.message("删除操作的范围或内容无效。")
                }
            }
            let changesText = LockedBundleStore.hash(operation.replacement) != operation.expectedTextHash
            guard allowingUnchanged || changesText else {
                throw WorkbenchError.message("这份候选与原文相同，没有可采用的修改。")
            }
            guard intent.scope.contains(where: {
                $0.documentID == operation.documentID && contains($0.range, operation.range)
            }) else { throw WorkbenchError.message("候选超出了作者本轮允许修改的范围。") }
            for protected in intent.protectedSpans where protected.documentID == operation.documentID {
                let start = operation.range.location
                let end = start + operation.range.length
                let protectedEnd = protected.range.location + protected.range.length
                let touches = operation.range.length == 0
                    ? start > protected.range.location && start < protectedEnd
                    : start < protectedEnd && protected.range.location < end
                guard !touches || (allowingUnchanged && !changesText) else {
                    throw WorkbenchError.message("本轮修改碰到了作者要求保持原样的文字。")
                }
            }
        }
        var result: [UUID: String] = [:]
        for documentID in Set(changeSet.operations.map(\.documentID)) {
            guard let document = documents[documentID] else { throw WorkbenchError.message("修改文档不存在。") }
            let operations = changeSet.operations.filter { $0.documentID == documentID }
                .sorted { $0.range.location < $1.range.location }
            for index in operations.indices where index > 0 {
                guard !overlap(operations[index - 1].range, operations[index].range) else {
                    throw WorkbenchError.message("候选包含重叠或位置次序不明确的修改，请重新生成这一处。")
                }
            }
            var text = document.text
            for operation in operations.reversed() {
                text = (text as NSString).replacingCharacters(in: operation.range.nsRange, with: operation.replacement)
            }
            guard allowingUnchanged || LockedBundleStore.hash(text) != document.contentHash else {
                throw WorkbenchError.message("这组修改抵消后与原稿相同，无需采用。")
            }
            // Require undo anchors to remain whole characters after the replacement too.
            // For example, inserting an isolated combining mark must not silently join a protected glyph.
            var offset = 0
            for operation in operations {
                _ = try validatedRange(.init(location: operation.range.location + offset,
                    length: operation.replacement.utf16.count), in: text)
                offset += operation.replacement.utf16.count - operation.range.length
            }
            result[documentID] = text
        }
        return result
    }

    static func beginGeneration(_ branch: CreativeRevisionBranch, requestText: String,
                                requestID: UUID = UUID()) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard [.draft, .ready, .interrupted].contains(branch.status), branch.requestID == nil,
              !requestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("这一轮暂不能开始新请求；请保留候选或从当前原稿新开一轮。")
        }
        var next = branch
        next.status = .generating
        next.requestID = requestID
        next.pendingInstruction = requestText
        next.errorMessage = nil
        next.messages.append(.init(role: .author, text: requestText))
        return next
    }

    static func appendCandidate(_ branch: CreativeRevisionBranch, changeSet: CreativeChangeSet,
                                reply: String, requestText: String = "", source: CreativeCandidateSource,
                                provider: String? = nil, model: String? = nil,
                                requestID: UUID? = nil) throws -> CreativeRevisionBranch {
        try validate(branch)
        if source == .ai {
            guard branch.status == .generating, let requestID, branch.requestID == requestID else {
                throw WorkbenchError.message("请求已停止或被新的操作取代，迟到结果没有写入候选。")
            }
        } else {
            guard [.draft, .ready, .interrupted, .generating].contains(branch.status) else {
                throw WorkbenchError.message("已采用或终止的候选不能原地改写，请新开一轮。")
            }
        }
        _ = try applying(changeSet: changeSet, intent: branch.intent,
            currentDocuments: branch.sourceDocuments, allowingUnchanged: true)
        guard !branch.revisions.contains(where: { $0.changeSet.id == changeSet.id }) else {
            throw WorkbenchError.message("这一份候选已经保存，未重复追加。")
        }
        var next = branch
        let revision = CreativeCandidateRevision(id: UUID(), number: branch.revisions.count + 1,
            parentRevisionID: branch.activeRevisionID, createdAt: .now, source: source,
            requestText: requestText.isEmpty ? (branch.pendingInstruction ?? "") : requestText,
            reply: reply, provider: source == .ai ? provider : nil, model: source == .ai ? model : nil,
            changeSet: changeSet)
        next.revisions.append(revision)
        next.activeRevisionID = revision.id
        next.status = .ready
        next.requestID = nil
        next.pendingInstruction = nil
        next.errorMessage = nil
        if !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            next.messages.append(.init(role: .assistant, text: reply))
        }
        try validate(next)
        return next
    }

    static func finishDiscussion(_ branch: CreativeRevisionBranch, reply: String,
                                 requestID: UUID) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard branch.status == .generating, branch.requestID == requestID,
              !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("请求已停止，或回复没有内容。")
        }
        var next = branch
        next.status = branch.activeRevisionID == nil ? .draft : .ready
        next.requestID = nil
        next.pendingInstruction = nil
        next.errorMessage = nil
        next.messages.append(.init(role: .assistant, text: reply))
        return next
    }

    static func editCandidate(_ branch: CreativeRevisionBranch,
                              replacement: String) throws -> CreativeRevisionBranch {
        guard let active = branch.activeRevision, active.changeSet.operations.count == 1,
              let operation = active.changeSet.operations.first else {
            throw WorkbenchError.message("请先选中一份单段候选再手改。")
        }
        let kind: CreativePatchKind = operation.range.length == 0 ? .insert : (replacement.isEmpty ? .delete : .replace)
        let changed = CreativePatchOperation(documentID: operation.documentID, kind: kind,
            range: operation.range, expectedTextHash: operation.expectedTextHash, replacement: replacement)
        let changeSet = CreativeChangeSet(intentID: active.changeSet.intentID, scope: active.changeSet.scope,
            readSet: active.changeSet.readSet, operations: [changed])
        return try appendCandidate(branch, changeSet: changeSet, reply: "", requestText: "作者手改候选", source: .author)
    }

    static func selectCandidate(_ branch: CreativeRevisionBranch,
                                revisionID: UUID) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard [.ready, .interrupted].contains(branch.status),
              branch.revisions.contains(where: { $0.id == revisionID }) else {
            throw WorkbenchError.message("当前不能切换到这份候选。")
        }
        var next = branch
        next.activeRevisionID = revisionID
        next.status = .ready
        next.errorMessage = nil
        return next
    }

    static func interrupt(_ branch: CreativeRevisionBranch, requestID: UUID? = nil) -> CreativeRevisionBranch {
        guard branch.status == .generating,
              requestID == nil || requestID == branch.requestID else { return branch }
        var next = branch
        next.status = .interrupted
        next.requestID = nil
        next.pendingInstruction = nil
        next.errorMessage = "这次请求已停止，已保存的文字与候选仍在。"
        return next
    }

    static func failGeneration(_ branch: CreativeRevisionBranch, requestID: UUID,
                               reason: String) -> CreativeRevisionBranch {
        guard branch.status == .generating, branch.requestID == requestID else { return branch }
        var next = interrupt(branch, requestID: requestID)
        next.errorMessage = reason
        return next
    }

    static func cancel(_ branch: CreativeRevisionBranch) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard [.draft, .generating, .ready, .interrupted, .cancelled].contains(branch.status) else {
            throw WorkbenchError.message("正文写入已开始或已完成，不能通过取消改变采用记录。")
        }
        var next = branch
        next.status = .cancelled
        next.requestID = nil
        next.pendingInstruction = nil
        return next
    }

    static func prepareAdoption(_ branch: CreativeRevisionBranch,
                                currentDocuments: [CreativeDocumentSnapshot]) throws -> CreativePreparedChange {
        try validate(branch)
        guard [.ready, .interrupted].contains(branch.status), branch.requestID == nil,
              branch.adoptionReceipt == nil, let candidate = branch.activeRevision else {
            throw WorkbenchError.message("这份候选已处理、正在写入或不可采用，未重复写入正文。")
        }
        let changes = candidate.changeSet
        // The editor integration currently owns one document transaction. Do not imply multi-document atomicity.
        guard Set(changes.operations.map(\.documentID)) == Set([branch.documentID]) else {
            throw WorkbenchError.message("当前采用入口只支持一个文档；跨文档候选需要独立事务支持。")
        }
        let result = try applying(changeSet: changes, intent: branch.intent, currentDocuments: currentDocuments)
        let documents = try documentMap(currentDocuments)
        let ids = result.keys.sorted { $0.uuidString < $1.uuidString }
        let before = try ids.map { id -> CreativeReadSetEntry in
            guard let document = documents[id] else { throw WorkbenchError.message("采用依据缺失。") }
            return .init(documentID: id, contentHash: document.contentHash)
        }
        let after = try ids.map { id -> CreativeReadSetEntry in
            guard let text = result[id] else { throw WorkbenchError.message("采用结果缺少目标正文。") }
            return .init(documentID: id, contentHash: LockedBundleStore.hash(text))
        }
        var next = branch
        next.status = .applying
        next.errorMessage = nil
        next.adoptionReceipt = CreativeAdoptionReceipt(id: UUID(), candidateRevisionID: candidate.id,
            changeSetID: changes.id, before: before, after: after, preparedAt: .now)
        return CreativePreparedChange(branch: next, changeSet: changes, intent: branch.intent, resultTexts: result)
    }

    static func finishAdoption(_ branch: CreativeRevisionBranch,
                               currentDocuments: [CreativeDocumentSnapshot]) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard [.applying, .applied].contains(branch.status), let receipt = branch.adoptionReceipt,
              try matches(receipt.after, documents: currentDocuments) else {
            throw WorkbenchError.message("正文尚未与采用回执一致，不能标记为已采用。")
        }
        var next = branch
        next.status = .applied
        next.adoptionReceipt?.appliedAt = receipt.appliedAt ?? .now
        return next
    }

    static func prepareUndo(_ branch: CreativeRevisionBranch,
                            currentDocuments: [CreativeDocumentSnapshot]) throws -> CreativePreparedChange {
        try validate(branch)
        guard branch.status == .applied, let receipt = branch.adoptionReceipt,
              let candidate = branch.revisions.first(where: { $0.id == receipt.candidateRevisionID }),
              try matches(receipt.after, documents: currentDocuments) else {
            throw WorkbenchError.message("采用后的正文又有改动，不能覆盖后续创作；请使用编辑器撤销或历史版本比较。")
        }
        let originals = try documentMap(branch.sourceDocuments)
        let current = try documentMap(currentDocuments)
        var operations: [CreativePatchOperation] = []
        var inverseSources: [CreativeDocumentSnapshot] = []
        for entry in receipt.before {
            guard let original = originals[entry.documentID], let document = current[entry.documentID] else {
                throw WorkbenchError.message("撤销所需原稿快照缺失。")
            }
            let forward = candidate.changeSet.operations.filter { $0.documentID == entry.documentID }
            guard let start = forward.map(\.range.location).min(),
                  let end = forward.map({ $0.range.location + $0.range.length }).max() else {
                throw WorkbenchError.message("撤销补丁没有正文位置。")
            }
            let oldRange = CreativeTextRange(location: start, length: end - start)
            let replacement = String(original.text[try validatedRange(oldRange, in: original.text)])
            let length = end - start + forward.reduce(0) { $0 + $1.replacement.utf16.count - $1.range.length }
            let range = CreativeTextRange(location: start, length: length)
            let expected = String(document.text[try validatedRange(range, in: document.text)])
            let kind: CreativePatchKind = length == 0 ? .insert : (replacement.isEmpty ? .delete : .replace)
            operations.append(.init(documentID: entry.documentID, kind: kind, range: range,
                expectedTextHash: LockedBundleStore.hash(expected), replacement: replacement))
            inverseSources.append(document)
        }
        let intent = CreativeIntent(projectID: branch.projectID, instruction: "撤销这一轮已采用的修改",
            scope: operations.map { .init(documentID: $0.documentID, range: $0.range) })
        let changes = CreativeChangeSet(intentID: intent.id, scope: intent.scope,
            readSet: inverseSources.map { .init(documentID: $0.documentID, contentHash: $0.contentHash) },
            operations: operations)
        let result = try applying(changeSet: changes, intent: intent, currentDocuments: inverseSources)
        guard receipt.before.allSatisfy({ result[$0.documentID].map(LockedBundleStore.hash) == $0.contentHash }) else {
            throw WorkbenchError.message("撤销结果与原稿不符，未写入正文。")
        }
        var next = branch
        next.status = .reverting
        return CreativePreparedChange(branch: next, changeSet: changes, intent: intent, resultTexts: result)
    }

    static func finishUndo(_ branch: CreativeRevisionBranch,
                           currentDocuments: [CreativeDocumentSnapshot]) throws -> CreativeRevisionBranch {
        try validate(branch)
        guard [.reverting, .reverted].contains(branch.status), let receipt = branch.adoptionReceipt,
              try matches(receipt.before, documents: currentDocuments) else {
            throw WorkbenchError.message("正文尚未恢复到回执中的原稿，不能标记为已撤销。")
        }
        var next = branch
        next.status = .reverted
        next.adoptionReceipt?.revertedAt = receipt.revertedAt ?? .now
        return next
    }

    /// Inspect durable hashes after an interrupted process. Never replay an editor write here.
    static func recover(_ branch: CreativeRevisionBranch,
                        currentDocuments: [CreativeDocumentSnapshot]) throws -> CreativeRevisionBranch {
        try validate(branch)
        if branch.status == .generating { return interrupt(branch) }
        var next = branch
        if let receipt = branch.adoptionReceipt {
            let isBefore = try matches(receipt.before, documents: currentDocuments)
            let isAfter = try matches(receipt.after, documents: currentDocuments)
            switch branch.status {
            case .applying:
                if isAfter {
                    next.status = .applied
                    next.adoptionReceipt?.appliedAt = receipt.appliedAt ?? .now
                } else if isBefore {
                    next.status = .ready
                    next.adoptionReceipt = nil
                    next.errorMessage = "上次采用尚未写入正文，候选保留，未自动重放。"
                } else {
                    next.status = .conflicted
                    next.errorMessage = "正文与写入前后回执都不一致，已停止自动恢复；请比较保存的原稿与当前正文。"
                }
            case .reverting:
                if isBefore {
                    next.status = .reverted
                    next.adoptionReceipt?.revertedAt = receipt.revertedAt ?? .now
                } else if isAfter {
                    next.status = .applied
                    next.errorMessage = "上次撤销尚未写入正文，没有自动重放。"
                } else {
                    next.status = .conflicted
                    next.errorMessage = "撤销期间正文发生变化，已保留快照并停止自动恢复。"
                }
            case .applied:
                if isBefore {
                    next.status = .reverted
                    next.adoptionReceipt?.revertedAt = receipt.revertedAt ?? .now
                }
            case .reverted:
                if isAfter {
                    next.status = .applied
                    next.errorMessage = nil
                }
            default: break
            }
        } else if [.ready, .interrupted].contains(branch.status), let active = branch.activeRevision,
                  try !matches(active.changeSet.readSet, documents: currentDocuments) {
            next.status = .interrupted
            next.errorMessage = "本轮实际读取的原稿已更新，旧候选保留供比较；请基于当前原稿新开一轮。"
        }
        try validate(next)
        return next
    }

    static func validate(_ branch: CreativeRevisionBranch) throws {
        let documents = try documentMap(branch.sourceDocuments)
        guard branch.schemaVersion == 1, branch.revision >= 0,
              branch.projectID == branch.intent.projectID, documents[branch.documentID] != nil,
              branch.intent.scope.contains(where: { $0.documentID == branch.documentID }),
              Set(branch.revisions.map(\.id)).count == branch.revisions.count,
              Set(branch.revisions.map { $0.changeSet.id }).count == branch.revisions.count,
              Set(branch.messages.map(\.id)).count == branch.messages.count,
              branch.messages.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkbenchError.message("创作候选记录结构无效，请保留文件与原稿。")
        }
        try validateIntent(branch.intent, documents: documents)
        var previousIDs: Set<UUID> = []
        for (index, revision) in branch.revisions.enumerated() {
            guard revision.number == index + 1,
                  (index == 0 ? revision.parentRevisionID == nil : revision.parentRevisionID.map(previousIDs.contains) == true) else {
                throw WorkbenchError.message("候选版本历史的顺序或父版本无效。")
            }
            _ = try applying(changeSet: revision.changeSet, intent: branch.intent,
                currentDocuments: branch.sourceDocuments, allowingUnchanged: true)
            previousIDs.insert(revision.id)
        }
        guard (branch.revisions.isEmpty ? branch.activeRevisionID == nil : branch.activeRevision != nil),
              branch.status != .ready || branch.activeRevision != nil,
              branch.status != .draft || branch.activeRevision == nil else {
            throw WorkbenchError.message("当前候选版本引用无效。")
        }
        if branch.status == .generating {
            guard branch.requestID != nil, let instruction = branch.pendingInstruction,
                  !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("生成请求身份不完整。")
            }
        } else if branch.requestID != nil || branch.pendingInstruction != nil {
            throw WorkbenchError.message("已结束的请求仍含有效任务身份。")
        }
        let hasReceipt = [.applying, .applied, .reverting, .reverted, .conflicted].contains(branch.status)
        guard hasReceipt == (branch.adoptionReceipt != nil) else {
            throw WorkbenchError.message("采用状态与持久回执不一致。")
        }
        if let receipt = branch.adoptionReceipt {
            guard let candidate = branch.revisions.first(where: { $0.id == receipt.candidateRevisionID }),
                  candidate.id == branch.activeRevisionID, receipt.changeSetID == candidate.changeSet.id else {
                throw WorkbenchError.message("采用回执没有对应的候选。")
            }
            let results = try applying(changeSet: candidate.changeSet, intent: branch.intent,
                currentDocuments: branch.sourceDocuments)
            let ids = Set(results.keys)
            guard Set(receipt.before.map(\.documentID)) == ids, Set(receipt.after.map(\.documentID)) == ids,
                  receipt.before.count == ids.count, receipt.after.count == ids.count,
                  receipt.before.allSatisfy({ documents[$0.documentID]?.contentHash == $0.contentHash }),
                  receipt.after.allSatisfy({ results[$0.documentID].map(LockedBundleStore.hash) == $0.contentHash }),
                  ![.applied, .reverting, .reverted].contains(branch.status) || receipt.appliedAt != nil,
                  branch.status != .reverted || receipt.revertedAt != nil else {
                throw WorkbenchError.message("采用回执与保存的原稿、候选不相符。")
            }
        }
    }

    /// The store serializes these transitions on MainActor and checks the disk revision before writing.
    static func validateTransition(from previous: CreativeRevisionBranch, to next: CreativeRevisionBranch) throws {
        guard previous.id == next.id, previous.projectID == next.projectID,
              previous.documentID == next.documentID, previous.createdAt == next.createdAt,
              try sameRecord(previous.intent, next.intent),
              try sameRecord(previous.sourceDocuments, next.sourceDocuments),
              next.revisions.count >= previous.revisions.count, next.messages.count >= previous.messages.count,
              try sameRecord(previous.revisions, Array(next.revisions.prefix(previous.revisions.count))),
              try sameRecord(previous.messages, Array(next.messages.prefix(previous.messages.count))) else {
            throw WorkbenchError.message("旧原稿、创作意图或已保存候选不能被覆盖；请建立新一轮。")
        }
        let allowed: Set<CreativeBranchStatus>
        switch previous.status {
        case .draft: allowed = [.draft, .generating, .ready, .cancelled]
        case .generating: allowed = [.generating, .draft, .ready, .interrupted, .cancelled]
        case .ready: allowed = [.ready, .generating, .interrupted, .cancelled, .applying]
        case .interrupted: allowed = [.interrupted, .ready, .generating, .cancelled, .applying]
        case .applying: allowed = [.applying, .applied, .ready, .conflicted]
        case .applied: allowed = [.applied, .reverting, .reverted]
        case .reverting: allowed = [.reverting, .applied, .reverted, .conflicted]
        case .reverted: allowed = [.reverted, .applied]
        case .cancelled: allowed = [.cancelled]
        case .conflicted: allowed = [.conflicted]
        }
        guard allowed.contains(next.status) else { throw WorkbenchError.message("这个候选的状态已经变化，操作没有继续。") }
        if [.applying, .applied, .reverting, .reverted, .cancelled, .conflicted].contains(previous.status) {
            guard previous.revisions.count == next.revisions.count, previous.activeRevisionID == next.activeRevisionID,
                  previous.messages.count == next.messages.count else {
                throw WorkbenchError.message("已进入采用或终止阶段的候选历史不能再改变。")
            }
        }
        if let old = previous.adoptionReceipt, let new = next.adoptionReceipt {
            guard old.id == new.id, old.candidateRevisionID == new.candidateRevisionID,
                  old.changeSetID == new.changeSetID, old.before == new.before, old.after == new.after,
                  old.preparedAt == new.preparedAt,
                  old.appliedAt == nil || old.appliedAt == new.appliedAt,
                  old.revertedAt == nil || old.revertedAt == new.revertedAt else {
                throw WorkbenchError.message("已保存的采用回执不能改写。")
            }
        }
    }

    private static func validateIntent(_ intent: CreativeIntent,
                                       documents: [UUID: CreativeDocumentSnapshot]) throws {
        guard !intent.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !intent.scope.isEmpty, Set(intent.scope).count == intent.scope.count,
              Set(intent.protectedSpans.map(\.id)).count == intent.protectedSpans.count,
              Set(intent.decisions.map(\.id)).count == intent.decisions.count,
              intent.preservations.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkbenchError.message("请保留明确的创作要求与修改范围。")
        }
        if let goal = intent.writingGoal {
            guard intent.scope.count == 1, let scope = intent.scope.first,
                  let source = documents[scope.documentID] else {
                throw WorkbenchError.message("新写需要当前这一集的明确追加位置。")
            }
            try CreativeWritingScopePolicy.validate(goal: goal, range: scope.range, text: source.text)
        }
        for scope in intent.scope {
            guard let document = documents[scope.documentID] else { throw WorkbenchError.message("允许范围缺少原稿快照。") }
            _ = try validatedRange(scope.range, in: document.text)
        }
        for span in intent.protectedSpans {
            guard span.range.length > 0, let document = documents[span.documentID] else {
                throw WorkbenchError.message("保护文字的原稿快照缺失。")
            }
            let indices = try validatedRange(span.range, in: document.text)
            guard LockedBundleStore.hash(String(document.text[indices])) == span.contentHash else {
                throw WorkbenchError.message("保护文字与本轮原稿快照不一致。")
            }
        }
        for decision in intent.decisions {
            let valid: Bool
            switch decision.scope {
            case .intent(let id): valid = id == intent.id
            case .document(let id): valid = documents[id] != nil
            case .project(let id): valid = id == intent.projectID
            }
            guard decision.projectID == intent.projectID, valid,
                  !decision.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("作者决定的内容或作用范围无效。")
            }
        }
    }

    private static func documentMap(_ documents: [CreativeDocumentSnapshot]) throws -> [UUID: CreativeDocumentSnapshot] {
        guard !documents.isEmpty, Set(documents.map(\.documentID)).count == documents.count,
              documents.allSatisfy({ LockedBundleStore.hash($0.text) == $0.contentHash }) else {
            throw WorkbenchError.message("原稿快照缺失、重复或校验失败，请保留原始文件。")
        }
        return Dictionary(uniqueKeysWithValues: documents.map { ($0.documentID, $0) })
    }

    private static func operationMap(_ operations: [CreativePatchOperation]) throws -> [UUID: CreativePatchOperation] {
        let ids = Set(operations.map(\.id))
        guard !operations.isEmpty, ids.count == operations.count,
              operations.allSatisfy({ Set($0.requires).count == $0.requires.count && Set($0.requires).isSubset(of: ids) }) else {
            throw WorkbenchError.message("修改补丁不完整、重复，或缺少必须一起采用的关联修改。")
        }
        return Dictionary(uniqueKeysWithValues: operations.map { ($0.id, $0) })
    }

    private static func contains(_ outer: CreativeTextRange, _ inner: CreativeTextRange) -> Bool {
        inner.location >= outer.location && inner.location + inner.length <= outer.location + outer.length
    }

    private static func overlap(_ lhs: CreativeTextRange, _ rhs: CreativeTextRange) -> Bool {
        let leftEnd = lhs.location + lhs.length
        let rightEnd = rhs.location + rhs.length
        if lhs.length == 0 { return lhs.location >= rhs.location && lhs.location <= rightEnd }
        if rhs.length == 0 { return rhs.location >= lhs.location && rhs.location <= leftEnd }
        return lhs.location < rightEnd && rhs.location < leftEnd
    }

    private static func matches(_ entries: [CreativeReadSetEntry],
                                documents: [CreativeDocumentSnapshot]) throws -> Bool {
        let values = try documentMap(documents)
        return !entries.isEmpty && entries.allSatisfy { values[$0.documentID]?.contentHash == $0.contentHash }
    }

    /// Swift String equality treats canonical Unicode spellings as equal; immutable history preserves bytes too.
    private static func sameRecord<Value: Encodable>(_ lhs: Value, _ rhs: Value) throws -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(lhs) == encoder.encode(rhs)
    }
}
