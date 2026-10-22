import Foundation

@MainActor protocol WorkspaceBackupFlushing: AnyObject {
    func flushForBackup() throws
}

/// Weak ownership: closed editors never remain alive just because backups are enabled.
@MainActor enum WorkspaceBackupFlushRegistry {
    private static let participants = NSHashTable<AnyObject>.weakObjects()
    static func register(_ participant: any WorkspaceBackupFlushing) { participants.add(participant) }
    static func flush() throws {
        for case let participant as any WorkspaceBackupFlushing in participants.allObjects {
            try participant.flushForBackup()
        }
    }
}
