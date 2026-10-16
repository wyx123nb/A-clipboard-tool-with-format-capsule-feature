import SwiftUI
import ServiceManagement
import AppKit
import CapsuleCore

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @State private var loginEnabled = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                settingsSection("系统权限", symbol: "hand.raised") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Label(store.accessibilityAllowed ? "辅助功能已授权" : "需要辅助功能权限", systemImage: store.accessibilityAllowed ? "checkmark.circle.fill" : "exclamationmark.circle").foregroundStyle(store.accessibilityAllowed ? .green : .orange)
                                Text("用于读取其他应用选区、返回目标应用并粘贴。").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer(); Button("打开授权设置") { store.integration.requestAccessibility() }.controlSize(.small)
                        }
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(store.pasteCoordinationAvailable ? "普通 ⌘V 粘贴协调已启用" : "普通 ⌘V 协调尚未启用")
                                Text("需要系统允许键盘事件监听。未启用时仍会自动转换剪贴板；快速粘贴请使用专用快捷键。").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(); Button("检查事件监听") { store.integration.requestInputMonitoring(); store.integration.installPasteTap() }.controlSize(.small)
                        }
                    }
                }
                settingsSection("日常偏好", symbol: "slider.horizontal.3") {
                    VStack(spacing: 17) {
                        settingRow("开机自启", detail: store.integration.loginDescription) {
                            Toggle("开机自启", isOn: Binding(get: { loginEnabled }, set: { value in store.integration.setLogin(value); loginEnabled = store.integration.loginEnabled })).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        }
                        settingRow("外观", detail: "应用界面主题；图片配色在图片页面单独设置") {
                            Picker("外观", selection: $store.state.settings.appearance) { Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark") }.labelsHidden().frame(width: 140)
                        }
                        settingRow("默认导出格式", detail: "复制与拖动始终使用 PNG，保存时采用此格式") {
                            Picker("格式", selection: $store.state.settings.imageFormat) { Text("PNG").tag("png"); Text("JPG").tag("jpg") }.labelsHidden().frame(width: 100)
                        }
                    }
                }
                settingsSection("保存与记录", symbol: "square.stack.3d.up") {
                    VStack(spacing: 17) {
                        settingRow("格式胶囊数量", detail: "满额时按创建时间替换最早的胶囊") {
                            Picker("胶囊数量", selection: Binding(get: { store.state.settings.capsuleLimit }, set: { store.resize(capsules: $0, history: store.state.settings.historyLimit) })) { ForEach(1...5, id: \.self) { Text("\($0) 个").tag($0) } }.labelsHidden().frame(width: 100)
                        }
                        settingRow("历史记录数量", detail: "固定记录计入总容量；全部固定时暂停收录") {
                            Picker("历史数量", selection: Binding(get: { store.state.settings.historyLimit }, set: { store.resize(capsules: store.state.settings.capsuleLimit, history: $0) })) { ForEach(1...5, id: \.self) { Text("\($0) 条").tag($0) } }.labelsHidden().frame(width: 100)
                        }
                        settingRow("记录图片", detail: "保存原始图片，单次复制数据上限 32 MB") { Toggle("图片", isOn: $store.state.settings.recordImages).labelsHidden().toggleStyle(.switch).controlSize(.small) }
                        settingRow("记录文件引用", detail: "仅记录文件位置；移动或删除文件后，引用可能失效") { Toggle("文件", isOn: $store.state.settings.recordFiles).labelsHidden().toggleStyle(.switch).controlSize(.small) }
                    }
                }
                settingsSection("全局快捷键", symbol: "keyboard") {
                    VStack(spacing: 13) {
                        ForEach(ShortcutAction.allCases) { action in ShortcutRow(store: store, action: action) }
                        if !store.shortcutErrors.isEmpty {
                            ForEach(store.shortcutErrors, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                        HStack { Text("冲突的组合不会注册，请修改后重试。").font(.system(size: 10)).foregroundStyle(.secondary); Spacer(); Button("恢复默认") { store.state.settings.shortcuts = AppSettings().shortcuts; store.integration.registerHotKeys() }.controlSize(.small) }
                    }
                }
                settingsSection("本地数据", symbol: "lock.shield") {
                    VStack(alignment: .leading, spacing: 15) {
                        Text("胶囊、历史与设置仅保存在本机，不上传云端。历史可能包含你复制的个人内容，随时可以删除。").font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(5)
                        HStack {
                            Button("打开数据文件夹") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.storage.fileURL.deletingLastPathComponent().path) }
                            Spacer()
                            Button("清空历史", role: .destructive) { store.confirm("清空所有历史？", detail: "包括固定记录。此操作无法撤销。") { store.state.history.removeAll(); store.saveNow() } }
                            Button("清空胶囊", role: .destructive) { store.confirm("清空所有胶囊？", detail: "所有保存格式将被删除。此操作无法撤销。") { store.clipboard.restoreOriginalIfOwned(); store.state.capsules.removeAll(); store.state.activeCapsuleID = nil; store.saveNow() } }
                        }.controlSize(.small)
                    }
                }
                Text("格式胶囊 1.0.0 · 为 macOS 原生构建").font(.system(size: 10)).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(8)
            }.padding(28)
        }.onAppear { loginEnabled = store.integration.loginEnabled; _ = store.integration.refreshPermissions() }
    }
    func settingsSection<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol).font(.system(size: 13, weight: .semibold))
            Surface { content().font(.system(size: 12)) }
        }
    }
    func settingRow<Content: View>(_ title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 5) { Text(title); Text(detail).font(.system(size: 10)).foregroundStyle(.secondary) }
            Spacer(minLength: 18); content()
        }
    }
}

struct ShortcutRow: View {
    @ObservedObject var store: AppStore
    let action: ShortcutAction
    var shortcut: KeyboardShortcutSpec { store.state.settings.shortcuts[action.rawValue] ?? KeyboardShortcutSpec(key: action.defaultKey) }
    var body: some View {
        HStack(spacing: 7) {
            Text(action.title).font(.system(size: 11)).frame(width: 133, alignment: .leading)
            Spacer(minLength: 0)
            modifier("⌃", \.control); modifier("⌥", \.option); modifier("⌘", \.command); modifier("⇧", \.shift)
            Picker("按键", selection: Binding(get: { shortcut.key }, set: { value in update { $0.key = value } })) {
                ForEach(SystemIntegration.keyCodes.keys.sorted(), id: \.self) { Text($0 == "Space" ? "空格" : $0).tag($0) }
            }.labelsHidden().frame(width: 85)
        }
    }
    func modifier(_ label: String, _ path: WritableKeyPath<KeyboardShortcutSpec, Bool>) -> some View {
        Toggle(label, isOn: Binding(get: { shortcut[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } })).toggleStyle(.button).controlSize(.small).help(label)
    }
    func update(_ change: (inout KeyboardShortcutSpec) -> Void) {
        var spec = shortcut; change(&spec); store.state.settings.shortcuts[action.rawValue] = spec
        store.integration.registerHotKeys()
    }
}
