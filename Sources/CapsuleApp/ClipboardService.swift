import AppKit
import CapsuleCore

enum PasteMode { case original, plain, capsule }

@MainActor final class ClipboardService {
    weak var store: AppStore?
    let client: PasteboardClient
    var timer: Timer?
    var lastVersion: Int
    var ownedVersion: Int?
    var original: ClipboardSnapshot?
    var bypassVersion: Int?
    var busy = false
    var processing = false
    var lastCopyKeyTime = Date.distantPast
    var copyKeyVersion = 0
    var previousApplication: NSRunningApplication?
    var observer: NSObjectProtocol?
    var selectionEnvironment: SelectionEnvironment?
    private var selectionTargetPID: pid_t?
    private var selectionInterrupted = false
    private var liveSelectionEnvironment: SelectionEnvironment {
        SelectionEnvironment(
            hasPermission: { [weak self] in self?.store?.integration.refreshPermissions() ?? false },
            targetPID: { [weak self] in
                guard let target = self?.targetApplication(), !target.isTerminated else { return nil }
                return target.processIdentifier
            },
            frontmostPID: { NSWorkspace.shared.frontmostApplication?.processIdentifier },
            activate: { NSRunningApplication(processIdentifier: $0)?.activate(options: []) },
            sendCopy: { [weak self] in self?.store?.integration.sendKey(8, command: true) },
            readClipboard: { [client] in try client.read() },
            pause: { try await Task.sleep(nanoseconds: $0) }
        )
    }
    init(store: AppStore, client: PasteboardClient = PasteboardClient()) { self.store = store; self.client = client; lastVersion = client.version }
    func start() {
        previousApplication = NSWorkspace.shared.frontmostApplication
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                if let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.applicationActivated(application.processIdentifier)
                    if application.processIdentifier != ProcessInfo.processInfo.processIdentifier { self?.previousApplication = application }
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }
    func copyKeyPressed() {
        lastCopyKeyTime = Date(); copyKeyVersion = client.version
        if selectionTargetPID != nil { selectionInterrupted = true }
    }
    func applicationActivated(_ processIdentifier: pid_t) {
        // Keep interruption latched even if the user switches back before the next poll.
        if let selectionTargetPID, processIdentifier != selectionTargetPID { selectionInterrupted = true }
    }
    func poll() {
        guard !busy, client.version != lastVersion else { return }
        processCurrent()
    }
    /// Polls `condition` up to `attempts` times, sleeping `interval` nanoseconds between checks.
    func wait(_ attempts: Int, interval: UInt64 = 10_000_000, while condition: @escaping () -> Bool) async {
        for _ in 0..<attempts where condition() { try? await Task.sleep(nanoseconds: interval) }
    }
    func processCurrent() {
        guard !processing, let store else { return }
        processing = true
        defer { processing = false }
        let version = client.version
        guard version != lastVersion else { return }
        do {
            let snapshot = try client.read()
            guard client.version == version else { return }
            lastVersion = version; original = snapshot; ownedVersion = nil; bypassVersion = nil
            guard !snapshot.isConcealed else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication
            let source = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost?.localizedName
            let result = Library.record(snapshot, source: source, in: &store.state)
            if case .allPinned = result { store.report("历史已全部固定，暂停收录；取消固定后继续记录") }
            if store.state.settings.automaticFormatting, let capsule = store.activeCapsule, !snapshot.hasFiles, snapshot.image == nil, let text = snapshot.text {
                guard text.utf16.count <= CapsuleLimits.maxTextLength else { store.report("文本超过 50 万字符，保留原样剪贴板，已跳过自动转换"); return }
                let formatted = try RichText.snapshot(RichText.apply(capsule, to: text))
                if let count = client.write(formatted, ifUnchanged: version) { lastVersion = count; ownedVersion = count }
            }
        } catch { lastVersion = version; store.report(error.localizedDescription) }
    }
    func reapplyIfOwned() {
        guard !busy, let store else { return }
        guard store.state.settings.automaticFormatting, let capsule = store.activeCapsule else { restoreOriginalIfOwned(); return }
        guard let original, let version = ownedVersion ?? bypassVersion, client.version == version, !original.hasFiles, original.image == nil, let text = original.text else { return }
        do {
            if let count = client.write(try RichText.snapshot(RichText.apply(capsule, to: text)), ifUnchanged: version) { lastVersion = count; ownedVersion = count; bypassVersion = nil }
        } catch { store.fail(error) }
    }
    func restoreOriginalIfOwned() {
        guard !busy, let version = ownedVersion, let original else { return }
        if let count = client.write(original, ifUnchanged: version) { lastVersion = count; ownedVersion = nil; bypassVersion = count }
    }
    func currentOriginal() throws -> ClipboardSnapshot {
        if let ownedVersion, ownedVersion == client.version, let original { return original }
        return try client.read()
    }
    func transformed(_ snapshot: ClipboardSnapshot, mode: PasteMode) throws -> ClipboardSnapshot {
        switch mode {
        case .original: return snapshot
        case .plain:
            guard let text = snapshot.text else { throw CapsuleError.message("该记录没有纯文本内容。") }; return RichText.plain(text)
        case .capsule:
            guard let capsule = store?.activeCapsule else { throw CapsuleError.message("请先刷取并激活一个格式胶囊。") }
            guard !snapshot.hasFiles, snapshot.image == nil, let text = snapshot.text else { throw CapsuleError.message("格式胶囊仅应用于文本，图片和文件可原样粘贴。") }
            return try RichText.snapshot(RichText.apply(capsule, to: text))
        }
    }
    func writeInternal(_ snapshot: ClipboardSnapshot, bypass: Bool = true) throws {
        guard let count = client.write(snapshot) else { throw CapsuleError.message("写入剪贴板失败，请重试。") }
        lastVersion = count; ownedVersion = nil; original = nil; bypassVersion = bypass ? count : nil
    }
    func targetApplication() -> NSRunningApplication? {
        let current = NSWorkspace.shared.frontmostApplication
        if current?.processIdentifier != ProcessInfo.processInfo.processIdentifier { return current }
        return previousApplication
    }
    func coordinatedPaste() {
        guard !busy, let store else { return }
        busy = true
        let target = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            defer { busy = false }
            await wait(100) { self.processing }
            // A preceding copy command may not yet have published its new pasteboard.
            if Date().timeIntervalSince(lastCopyKeyTime) < 0.8 {
                await wait(30) { self.client.version == self.copyKeyVersion }
            }
            processCurrent()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target?.processIdentifier else {
                store.report("目标应用已切换，已取消本次粘贴"); return
            }
            store.integration.sendKey(9, command: true)
        }
    }
    func pasteCurrentCapsule() {
        guard !busy else { store?.report("正在处理选区，请稍后重试"); return }
        guard let store else { return }
        do { paste(try currentOriginal(), mode: .capsule) } catch { store.fail(error) }
    }
    func paste(_ snapshot: ClipboardSnapshot, mode: PasteMode) {
        guard !busy else { store?.report("正在处理选区，请稍后重试"); return }
        guard let store else { return }
        let target = targetApplication()
        do {
            let payload = try transformed(snapshot, mode: mode)
            try writeInternal(payload)
            guard store.integration.refreshPermissions(), let target, !target.isTerminated else {
                store.report("已复制到剪贴板，请返回目标应用手动粘贴"); return
            }
            busy = true
            Task { @MainActor in
                defer { busy = false }
                let version = client.version
                target.activate(options: [])
                await wait(30) { NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier }
                guard client.version == version, NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
                    store.report("目标或剪贴板已变化，已取消粘贴；内容仍可手动粘贴"); return
                }
                store.integration.sendKey(9, command: true); store.report("已粘贴到 \(target.localizedName ?? "目标应用")")
            }
        } catch { store.fail(error) }
    }
    func captureSelection(replacing id: UUID? = nil) {
        readSelection { [weak self] snapshot in self?.store?.capture(snapshot, replacing: id) }
    }
    func selectionToImage() {
        readSelection { [weak self] snapshot in
            guard let self, let store = self.store else { return }
            guard let text = snapshot.text, !text.isEmpty else { store.report("选区没有可转图片的文本"); return }
            store.imageText = text; store.show(.image)
        }
    }
    @discardableResult func readSelection(completion: @escaping (ClipboardSnapshot) -> Void) -> Task<Void, Never>? {
        guard !busy else { store?.report("正在处理选区，请稍后重试"); return nil }
        guard let store else { return nil }
        let environment = selectionEnvironment ?? liveSelectionEnvironment
        guard environment.hasPermission() else {
            store.error = "读取其他应用选区需要辅助功能权限。请到设置授权；也可以先手动复制，再从历史记录刷取格式或转成图片。"; store.show(.settings); return nil
        }
        guard let target = environment.targetPID() else { store.report("请先在其他应用选中文本"); return nil }
        busy = true
        // Track real copy/focus events throughout backup and activation as well as capture.
        selectionTargetPID = target; selectionInterrupted = false
        return Task { @MainActor in
            defer { selectionTargetPID = nil; busy = false; reapplyIfOwned() }
            do {
                let savedVersion = client.version
                let saved = try environment.readClipboard()
                guard client.version == savedVersion, !selectionInterrupted else {
                    store.report("剪贴板在备份期间发生变化，已取消读取选区"); return
                }
                // A concealed snapshot is only a privacy sentinel, never a restorable backup.
                guard !saved.isConcealed else {
                    store.report("当前剪贴板包含私密或临时内容，已保留原内容并取消读取选区"); return
                }
                let priorOwned = ownedVersion == savedVersion, priorOriginal = original, priorBypass = bypassVersion == savedVersion
                environment.activate(target)
                try await environment.wait(40) { !self.selectionInterrupted && environment.frontmostPID() != target }
                guard !selectionInterrupted, environment.frontmostPID() == target, client.version == savedVersion else {
                    store.report("应用或剪贴板已变化，已取消读取选区"); return
                }
                @MainActor func targetIsUnchanged() -> Bool { !selectionInterrupted && environment.frontmostPID() == target }
                environment.sendCopy()
                try await environment.wait(100) { self.client.version == savedVersion && targetIsUnchanged() }
                guard targetIsUnchanged() else {
                    store.report("检测到应用切换或新的复制操作，已取消读取选区并保留剪贴板"); return
                }
                guard client.version != savedVersion else { store.report("没有读到新选区，请确认已选中文本且目标应用支持复制"); return }
                let capturedVersion = client.version
                let selected = try environment.readClipboard()
                guard client.version == capturedVersion, targetIsUnchanged() else {
                    store.report("选区读取期间内容或目标发生变化，已保留新的剪贴板"); return
                }
                guard !selected.isConcealed else { store.report("已跳过私密或临时剪贴板内容"); return }
                // Give a second, user-initiated copy a chance to invalidate this transaction.
                try await environment.pause(40_000_000)
                try Task.checkCancellation()
                guard client.version == capturedVersion, targetIsUnchanged() else {
                    store.report("检测到新的复制操作或应用切换，已取消刷取以保留新内容"); return
                }
                guard let restored = client.write(saved, ifUnchanged: capturedVersion) else {
                    store.report("剪贴板恢复未完成，已取消读取选区"); return
                }
                lastVersion = restored; ownedVersion = priorOwned ? restored : nil; original = priorOriginal
                bypassVersion = priorBypass ? restored : nil
                completion(selected)
            } catch is CancellationError { store.report("已取消读取选区") }
              catch { store.fail(error) }
        }
    }
    func copyImage(_ data: Data) {
        guard let store else { return }
        do { try writeInternal(ClipboardSnapshot(items: [ClipboardItem([NSPasteboard.PasteboardType.png.rawValue: data])]))
            store.report("图片已复制，可粘贴到聊天或文档中")
        } catch { store.fail(error) }
    }
}
