import AppKit
import ApplicationServices
import Carbon
import ServiceManagement
import CapsuleCore

private let syntheticEventTag: Int64 = 0x4643415053554c45

private enum SystemSettingsURL {
    static let accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    static let inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
}

@MainActor final class SystemIntegration {
    weak var store: AppStore?
    var hotKeys: [EventHotKeyRef] = []
    var handler: EventHandlerRef?
    var eventTap: CFMachPort?
    var tapSource: CFRunLoopSource?
    var permissionTimer: Timer?
    static let keyCodes: [String: UInt32] = ["A":0,"S":1,"D":2,"F":3,"H":4,"G":5,"Z":6,"X":7,"C":8,"V":9,"B":11,"Q":12,"W":13,"E":14,"R":15,"Y":16,"T":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"9":25,"7":26,"8":28,"0":29,"O":31,"U":32,"I":34,"P":35,"L":37,"J":38,"K":40,"N":45,"M":46,"Space":49]
    init(store: AppStore) { self.store = store }
    func start() {
        registerHotKeys(); _ = refreshPermissions(); installPasteTap()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let allowed = self.refreshPermissions()
                if allowed && self.eventTap == nil { self.installPasteTap() }
            }
        }
    }
    @discardableResult func refreshPermissions() -> Bool {
        let allowed = AXIsProcessTrusted()
        if let store, store.accessibilityAllowed != allowed { store.accessibilityAllowed = allowed }
        return allowed
    }
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: SystemSettingsURL.accessibility)!)
    }
    func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        NSWorkspace.shared.open(URL(string: SystemSettingsURL.inputMonitoring)!)
    }
    func sendKey(_ code: CGKeyCode, command: Bool) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = command ? .maskCommand : []
            event?.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
            event?.post(tap: .cghidEventTap)
        }
    }
    func registerHotKeys() {
        guard let store else { return }
        hotKeys.forEach { UnregisterEventHotKey($0) }; hotKeys.removeAll(); store.shortcutErrors = []
        if handler == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard status == noErr, id.id > 0, Int(id.id) <= ShortcutAction.allCases.count else { return OSStatus(eventNotHandledErr) }
                let integration = Unmanaged<SystemIntegration>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { integration.store?.perform(ShortcutAction.allCases[Int(id.id) - 1]) }
                return noErr
            }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var used: [KeyboardShortcutSpec] = []
        for (index, action) in ShortcutAction.allCases.enumerated() {
            let shortcut = store.state.settings.shortcuts[action.rawValue] ?? KeyboardShortcutSpec(key: action.defaultKey)
            guard shortcut.control || shortcut.option || shortcut.command else { store.shortcutErrors.append("\(action.title)：至少需要 Control、Option 或 Command"); continue }
            guard !used.contains(shortcut), let code = Self.keyCodes[shortcut.key] else { store.shortcutErrors.append("\(action.title)：快捷键重复或无效"); continue }
            used.append(shortcut)
            var modifiers: UInt32 = 0
            if shortcut.control { modifiers |= UInt32(controlKey) }; if shortcut.option { modifiers |= UInt32(optionKey) }
            if shortcut.command { modifiers |= UInt32(cmdKey) }; if shortcut.shift { modifiers |= UInt32(shiftKey) }
            // Never reserve the system's standard copy/paste shortcuts.
            if shortcut.command && !shortcut.control && !shortcut.option && !shortcut.shift && [8, 9].contains(code) {
                store.shortcutErrors.append("\(action.title)：不能占用系统复制或粘贴快捷键"); continue
            }
            var reference: EventHotKeyRef?
            let result = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x46434150, id: UInt32(index + 1)), GetApplicationEventTarget(), 0, &reference)
            if result == noErr, let reference { hotKeys.append(reference) }
            else { store.shortcutErrors.append("\(action.title)：\(shortcut.display) 已被占用（\(result)）") }
        }
    }
    func installPasteTap() {
        guard refreshPermissions(), eventTap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, userData in
            guard let userData else { return Unmanaged.passUnretained(event) }
            let integration = Unmanaged<SystemIntegration>.fromOpaque(userData).takeUnretainedValue()
            return MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = integration.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown, event.getIntegerValueField(.eventSourceUserData) != syntheticEventTag,
                      let store = integration.store else { return Unmanaged.passUnretained(event) }
                let flags = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
                guard flags == .maskCommand else { return Unmanaged.passUnretained(event) }
                let code = event.getIntegerValueField(.keyboardEventKeycode)
                if code == 8 { store.clipboard.copyKeyPressed() }
                if code == 9, store.state.settings.automaticFormatting, store.activeCapsule != nil,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                    if !store.clipboard.busy { store.clipboard.coordinatedPaste(); return nil }
                }
                return Unmanaged.passUnretained(event)
            }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            store?.pasteCoordinationAvailable = false; return
        }
        eventTap = tap; tapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true); store?.pasteCoordinationAvailable = true
    }
    var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }
    var loginDescription: String {
        switch SMAppService.mainApp.status { case .enabled: return "已开启"; case .requiresApproval: return "请在系统登录项中批准"; case .notFound: return "请先将应用放入应用程序文件夹"; default: return "已关闭" }
    }
    func setLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            store?.report("开机自启：\(loginDescription)")
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { store?.fail(error) }
    }
}
