import AppKit
import SwiftUI
import CapsuleCore

enum AppPage: String, CaseIterable, Identifiable {
    case capsules = "格式胶囊", history = "剪贴板历史", image = "文本转图片", settings = "设置"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .capsules: return "capsule.lefthalf.filled"; case .history: return "clock.arrow.circlepath"; case .image: return "photo.on.rectangle.angled"; case .settings: return "slider.horizontal.3" }
    }
    var subtitle: String {
        switch self {
        case .capsules: return "收好喜欢的格式，让每次粘贴恰到好处。"
        case .history: return "刚才复制过的，都在这里。"
        case .image: return "把一段文字，变成一张值得分享的图片。"
        case .settings: return "按你的习惯，调整每一个细节。"
        }
    }
}

@MainActor final class AppStore: ObservableObject {
    @Published var state: PersistedState { didSet { scheduleSave() } }
    @Published var page: AppPage = .capsules
    @Published var status = "准备就绪 · 先选中一段富文本，刷取你的第一个格式"
    @Published var error: String?
    @Published var accessibilityAllowed = false
    @Published var pasteCoordinationAvailable = false
    @Published var shortcutErrors: [String] = []
    @Published var imageText = "把喜欢的格式，\n收进一枚胶囊。\n\n刷取一次，让每一次粘贴都保持你的风格。"
    let storage: StateStorage
    private let saveWorker: StateSaveWorker
    private var saveRevision: UInt64 = 0
    var saveTask: DispatchWorkItem?
    var storageReadFailed = false
    var showWindow: (() -> Void)?
    var toggleWindow: (() -> Void)?
    lazy var clipboard = ClipboardService(store: self)
    lazy var integration = SystemIntegration(store: self)
    init(storage: StateStorage = StateStorage(), saveOperation: ((PersistedState) throws -> Void)? = nil) {
        self.storage = storage
        self.saveWorker = StateSaveWorker(save: saveOperation ?? storage.save)
        do { state = try storage.load() }
        catch { state = PersistedState(); storageReadFailed = true; self.error = "无法读取本地数据：\(error.localizedDescription)\n原文件已保留，当前会话不会覆盖它。请在设置中打开数据文件夹检查。" }
    }
    var activeCapsule: FormatCapsule? { state.capsules.first { $0.id == state.activeCapsuleID } }
    func start() { clipboard.start(); integration.start() }
    func scheduleSave() {
        guard !storageReadFailed else { return }
        saveRevision &+= 1
        let revision = saveRevision
        saveTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.saveRevision == revision else { return }
            let snapshot = self.state
            self.saveWorker.enqueue(snapshot) { [weak self] result in
                guard let self, self.saveRevision == revision else { return }
                if case .failure(let error) = result { self.error = "本地保存失败：\(error.localizedDescription)" }
            }
        }
        saveTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
    func saveNow() {
        guard !storageReadFailed else { return }
        saveTask?.cancel(); saveTask = nil
        // Invalidate deliveries from earlier autosaves before waiting for them.
        saveRevision &+= 1
        if case .failure(let error) = saveWorker.flush(state) { self.error = "本地保存失败：\(error.localizedDescription)" }
    }
    func report(_ message: String) { status = message }
    func fail(_ error: Error) { self.error = error.localizedDescription }
    func clearHistory() { state.history.removeAll(); saveNow() }
    func clearCapsules() { clipboard.restoreOriginalIfOwned(); state.capsules.removeAll(); state.activeCapsuleID = nil; saveNow() }
    func select(_ capsule: FormatCapsule) {
        state.activeCapsuleID = capsule.id
        report("当前格式：\(capsule.name)"); clipboard.reapplyIfOwned()
    }
    func setAutomatic(_ enabled: Bool) {
        state.settings.automaticFormatting = enabled
        if enabled { clipboard.reapplyIfOwned() } else { clipboard.restoreOriginalIfOwned() }
        report(enabled ? "自动套用已开启" : "自动套用已暂停")
    }
    func cycleCapsule() {
        guard !state.capsules.isEmpty else { report("还没有胶囊，请先刷取格式"); return }
        let current = state.capsules.firstIndex { $0.id == state.activeCapsuleID } ?? -1
        select(state.capsules[(current + 1) % state.capsules.count])
    }
    func capture(_ snapshot: ClipboardSnapshot, replacing id: UUID? = nil) {
        do {
            let next = (state.capsules.compactMap { capsule -> Int? in
                guard capsule.name.hasPrefix("胶囊 ") else { return nil }; return Int(capsule.name.dropFirst(3))
            }.max() ?? 0) + 1
            var capsule = try RichText.capture(snapshot, name: "胶囊 \(next)")
            if let id, let index = state.capsules.firstIndex(where: { $0.id == id }) {
                capsule.id = id; capsule.name = state.capsules[index].name; capsule.createdAt = state.capsules[index].createdAt
                state.capsules[index] = capsule; state.activeCapsuleID = id; report("已替换 \(capsule.name) 的格式")
            } else {
                let removed = Library.addCapsule(capsule, to: &state)
                report(removed.map { "已刷取 \(capsule.name)，替换了最早的 \($0)" } ?? "已刷取并激活 \(capsule.name)")
            }
            clipboard.reapplyIfOwned()
        } catch { fail(error) }
    }
    func removeCapsule(_ id: UUID) {
        state.capsules.removeAll { $0.id == id }
        if state.activeCapsuleID == id { state.activeCapsuleID = state.capsules.first?.id }
        if activeCapsule == nil { clipboard.restoreOriginalIfOwned() } else { clipboard.reapplyIfOwned() }
    }
    func moveCapsule(_ sourceID: UUID, before targetID: UUID) {
        guard sourceID != targetID, let from = state.capsules.firstIndex(where: { $0.id == sourceID }) else { return }
        let value = state.capsules.remove(at: from)
        if let to = state.capsules.firstIndex(where: { $0.id == targetID }) { state.capsules.insert(value, at: to) }
    }
    func rename(_ capsule: FormatCapsule) {
        let alert = NSAlert(); alert.messageText = "重命名胶囊"; alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消")
        let field = NSTextField(string: capsule.name); field.frame = NSRect(x: 0, y: 0, width: 280, height: 26); alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let index = state.capsules.firstIndex(where: { $0.id == capsule.id }) {
            state.capsules[index].name = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        }
    }
    func confirm(_ title: String, detail: String, action: () -> Void) {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = detail; alert.alertStyle = .warning
        alert.addButton(withTitle: "确认"); alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { action() }
    }
    func resize(capsules: Int, history: Int) {
        do {
            var candidate = state; try Library.resize(&candidate, capsules: capsules, history: history)
            let removedCapsules = state.capsules.filter { old in !candidate.capsules.contains { $0.id == old.id } }.map(\.name)
            let removedHistory = state.history.filter { old in !candidate.history.contains { $0.id == old.id } }
            if !removedCapsules.isEmpty || !removedHistory.isEmpty {
                let previews = removedHistory.map { String(($0.snapshot.text ?? $0.snapshot.kind.title).prefix(50)) }.joined(separator: "\n")
                confirm("调整保存数量？", detail: "将移除胶囊：\(removedCapsules.isEmpty ? "无" : removedCapsules.joined(separator: "、"))\n将移除历史 \(removedHistory.count) 条：\n\(previews)") { state = candidate }
            } else { state = candidate }
            clipboard.reapplyIfOwned()
        } catch { fail(error) }
    }
    func show(_ page: AppPage) { self.page = page; showWindow?() }
    func perform(_ action: ShortcutAction) {
        switch action {
        case .capture: clipboard.captureSelection()
        case .paste: clipboard.pasteCurrentCapsule()
        case .cycle: cycleCapsule()
        case .history: show(.history)
        case .image: clipboard.selectionToImage()
        case .window: toggleWindow?()
        }
    }
}
