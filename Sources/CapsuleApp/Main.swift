import AppKit
import SwiftUI
import CapsuleCore

@main @MainActor enum FormatCapsuleMain {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        // NSApplication.delegate is assign-style; keep the delegate alive for the whole run loop.
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let store = AppStore()
    var window: NSWindow!
    var statusItem: NSStatusItem!
    func applicationDidFinishLaunching(_ notification: Notification) {
        buildApplicationMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "格式胶囊"; window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified; window.minSize = NSSize(width: 1000, height: 680)
        window.isReleasedWhenClosed = false; window.delegate = self
        window.contentView = NSHostingView(rootView: MainView(store: store))
        window.setFrameAutosaveName("FormatCapsule.MainWindow"); window.center()
        store.showWindow = { [weak self] in self?.presentWindow() }
        store.toggleWindow = { [weak self] in
            guard let self else { return }
            if self.window.isVisible && self.window.isKeyWindow { self.window.orderOut(nil) } else { self.presentWindow() }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "capsule.lefthalf.filled", accessibilityDescription: "格式胶囊")
        statusItem.button?.toolTip = "格式胶囊 · 点击切换格式、查看历史"
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu
        store.start()
        // Login launches stay in the menu bar; regular launches show the workspace.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !loginLaunch { presentWindow() }
    }
    func presentWindow() {
        window.makeKeyAndOrderFront(nil); NSApplication.shared.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { presentWindow(); return true }
    func applicationWillTerminate(_ notification: Notification) { store.saveNow() }
    func buildApplicationMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); menu.addItem(appItem)
        let app = NSMenu(); appItem.submenu = app
        app.addItem(withTitle: "关于格式胶囊", action: #selector(about), keyEquivalent: "").target = self
        app.addItem(.separator()); app.addItem(withTitle: "退出格式胶囊", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); menu.addItem(editItem); let edit = NSMenu(title: "编辑"); editItem.submenu = edit
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApplication.shared.mainMenu = menu
    }
    @objc func about() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.applicationName: "格式胶囊", .applicationVersion: "1.0.0", .credits: NSAttributedString(string: "刷取一次，让格式跟随每一次粘贴。\n所有内容保存在本机。")])
    }
    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: store.activeCapsule.map { "当前格式：\($0.name)" } ?? "还没有激活的格式胶囊", action: nil, keyEquivalent: ""); menu.addItem(title)
        add("自动套用格式", #selector(toggleAutomatic), to: menu).state = store.state.settings.automaticFormatting ? .on : .off
        menu.addItem(.separator())
        for capsule in store.state.capsules {
            let item = add(capsule.name, #selector(selectCapsule(_:)), to: menu); item.representedObject = capsule.id.uuidString
            item.state = capsule.id == store.state.activeCapsuleID ? .on : .off
        }
        menu.addItem(.separator())
        add("刷取选区格式", #selector(capture), to: menu)
        add("查看剪贴板历史", #selector(history), to: menu)
        add("选区转图片", #selector(image), to: menu)
        add("设置…", #selector(settings), to: menu)
        add("显示主窗口", #selector(show), to: menu)
        menu.addItem(.separator()); add("退出格式胶囊", #selector(quit), to: menu)
    }
    @discardableResult func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item); return item
    }
    @objc func selectCapsule(_ item: NSMenuItem) {
        if let id = item.representedObject as? String, let capsule = store.state.capsules.first(where: { $0.id.uuidString == id }) { store.select(capsule) }
    }
    @objc func toggleAutomatic() { store.setAutomatic(!store.state.settings.automaticFormatting) }
    @objc func capture() { store.clipboard.captureSelection() }
    @objc func history() { store.show(.history) }
    @objc func image() { store.clipboard.selectionToImage() }
    @objc func settings() { store.show(.settings) }
    @objc func show() { presentWindow() }
    @objc func quit() { NSApplication.shared.terminate(nil) }
}
