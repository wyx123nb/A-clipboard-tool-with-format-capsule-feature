import Foundation

public enum HistoryInsertResult { case inserted, duplicate, allPinned, ignored }

public enum Library {
    @discardableResult
    public static func addCapsule(_ capsule: FormatCapsule, to state: inout PersistedState) -> String? {
        let limit = min(CapsuleLimits.capsuleCount.upperBound, max(CapsuleLimits.capsuleCount.lowerBound, state.settings.capsuleLimit))
        var removed: String?
        if state.capsules.count >= limit, let oldest = state.capsules.min(by: { $0.createdAt < $1.createdAt }) {
            removed = oldest.name; state.capsules.removeAll { $0.id == oldest.id }
        }
        state.capsules.append(capsule); state.activeCapsuleID = capsule.id
        return removed
    }
    @discardableResult
    public static func record(_ snapshot: ClipboardSnapshot, source: String?, in state: inout PersistedState) -> HistoryInsertResult {
        guard !snapshot.items.isEmpty, !snapshot.isConcealed else { return .ignored }
        if snapshot.hasFiles && !state.settings.recordFiles { return .ignored }
        if snapshot.kind == .image && !state.settings.recordImages { return .ignored }
        guard snapshot.text != nil || snapshot.image != nil || snapshot.hasFiles else { return .ignored }
        // File history stores references only, never opaque application payloads or file contents.
        let stored = snapshot.hasFiles ? ClipboardSnapshot(items: snapshot.items.compactMap { item in
            guard let url = item.representations["public.file-url"] else { return nil }
            return ClipboardItem(["public.file-url": url])
        }) : snapshot
        if let first = state.history.first, first.snapshot == stored {
            state.history[0].copiedAt = Date(); state.history[0].sourceApplication = source
            return .duplicate
        }
        if state.history.count >= state.settings.historyLimit {
            guard let index = state.history.lastIndex(where: { !$0.pinned }) else { return .allPinned }
            state.history.remove(at: index)
        }
        state.history.insert(ClipboardEntry(snapshot: stored, sourceApplication: source), at: 0)
        return .inserted
    }
    public static func resize(_ state: inout PersistedState, capsules: Int, history: Int) throws {
        guard CapsuleLimits.capsuleCount.contains(capsules), CapsuleLimits.historyCount.contains(history) else { throw CapsuleError.message("数量应在 1–5 之间。") }
        guard state.history.filter(\.pinned).count <= history else { throw CapsuleError.message("固定记录超过新容量，请先取消部分固定。") }
        while state.history.count > history, let index = state.history.lastIndex(where: { !$0.pinned }) { state.history.remove(at: index) }
        while state.capsules.count > capsules, let oldest = state.capsules.min(by: { $0.createdAt < $1.createdAt }) { state.capsules.removeAll { $0.id == oldest.id } }
        if !state.capsules.contains(where: { $0.id == state.activeCapsuleID }) { state.activeCapsuleID = state.capsules.first?.id }
        state.settings.capsuleLimit = capsules; state.settings.historyLimit = history
    }
}

public struct StateStorage {
    public let fileURL: URL
    public init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FormatCapsule", isDirectory: true)
        fileURL = base.appendingPathComponent("library.json")
    }
    public func load() throws -> PersistedState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return PersistedState() }
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(contentsOf: fileURL))
        guard state.schemaVersion == 1, CapsuleLimits.capsuleCount.contains(state.settings.capsuleLimit), CapsuleLimits.historyCount.contains(state.settings.historyLimit) else {
            throw CapsuleError.message("本地数据版本或容量不受支持，原文件已保留。")
        }
        return state
    }
    public func save(_ state: PersistedState) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(state)
        try data.write(to: fileURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
