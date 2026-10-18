import AppKit

/// Shared limits and pasteboard safety constants, referenced by both modules.
public enum CapsuleLimits {
    public static let capsuleCount = 1...5
    public static let historyCount = 1...5
    public static let maxTextLength = 500_000
    public static let maxClipboardBytes = 32 * 1024 * 1024
}

public enum PasteboardSafety {
    /// Types marking content that must never be recorded or transformed (password managers, transient UI).
    public static let concealedTypes: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
}

public struct RGBA: Codable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
    public init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        red = c.redComponent; green = c.greenComponent; blue = c.blueComponent; alpha = c.alphaComponent
    }
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        red = r; green = g; blue = b; alpha = a
    }
    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

public struct CardStyle: Codable, Equatable {
    public var background = RGBA(0.97, 0.96, 0.93)
    public var padding: Double = 40
    public var cornerRadius: Double = 20
    public var borderWidth: Double = 0
    public var borderColor = RGBA(0.78, 0.79, 0.82)
    public var shadow: Double = 12
    public init() {}
}

public struct FormatCapsule: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var templateRTF: Data
    public var card: CardStyle
    public var fontWarnings: [String] = []
    public init(name: String, templateRTF: Data, card: CardStyle = .init(), createdAt: Date = Date()) {
        id = UUID(); self.name = name; self.createdAt = createdAt
        self.templateRTF = templateRTF; self.card = card
    }
    public var attributedText: NSAttributedString {
        (try? NSAttributedString(data: templateRTF, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)) ?? NSAttributedString(string: "")
    }
    enum CodingKeys: String, CodingKey { case id, name, createdAt, templateRTF, card, fontWarnings }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id); name = try values.decode(String.self, forKey: .name)
        createdAt = try values.decode(Date.self, forKey: .createdAt); templateRTF = try values.decode(Data.self, forKey: .templateRTF)
        card = try values.decode(CardStyle.self, forKey: .card); fontWarnings = try values.decodeIfPresent([String].self, forKey: .fontWarnings) ?? []
    }
}

public struct ClipboardItem: Codable, Equatable {
    public var representations: [String: Data]
    public init(_ representations: [String: Data]) { self.representations = representations }
}

public struct ClipboardSnapshot: Codable, Equatable {
    public var items: [ClipboardItem]
    public init(items: [ClipboardItem]) { self.items = items }
    public static let empty = ClipboardSnapshot(items: [])
    public func data(_ type: NSPasteboard.PasteboardType) -> Data? {
        items.lazy.compactMap { $0.representations[type.rawValue] }.first
    }
    public var hasRichText: Bool { data(.rtf) != nil || data(.html) != nil || data(.rtfd) != nil }
    public var hasFiles: Bool { data(.fileURL) != nil }
    public var isConcealed: Bool {
        items.contains { item in item.representations.keys.contains { PasteboardSafety.concealedTypes.contains($0) } }
    }
    public var text: String? {
        if let bytes = data(.string), let value = String(data: bytes, encoding: .utf8) { return value }
        return try? RichText.read(self).string
    }
    public var image: NSImage? {
        if let bytes = data(.png) ?? data(.tiff) { return NSImage(data: bytes) }
        return nil
    }
    public var byteCount: Int { items.reduce(0) { $0 + $1.representations.values.reduce(0) { $0 + $1.count } } }
    public var kind: EntryKind {
        if hasFiles { return .file }
        if image != nil { return .image }
        if hasRichText { return .richText }
        return .text
    }
}

public enum EntryKind: String, Codable {
    case text, richText, image, file
    public var title: String {
        switch self { case .text: return "纯文本"; case .richText: return "富文本"; case .image: return "图片"; case .file: return "文件引用" }
    }
    public var symbol: String {
        switch self { case .text: return "text.alignleft"; case .richText: return "textformat"; case .image: return "photo"; case .file: return "doc" }
    }
}

public struct ClipboardEntry: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var snapshot: ClipboardSnapshot
    public var copiedAt = Date()
    public var sourceApplication: String?
    public var pinned = false
    public init(snapshot: ClipboardSnapshot, sourceApplication: String? = nil) {
        self.snapshot = snapshot; self.sourceApplication = sourceApplication
    }
}

public enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    case capture, paste, cycle, history, image, window
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .capture: return "刷取选区格式"; case .paste: return "套用胶囊并粘贴"
        case .cycle: return "切换胶囊"; case .history: return "打开历史记录"
        case .image: return "选区转图片"; case .window: return "显示 / 隐藏窗口"
        }
    }
    public var defaultKey: String {
        switch self { case .capture: return "F"; case .paste: return "V"; case .cycle: return "C"; case .history: return "H"; case .image: return "I"; case .window: return "Space" }
    }
}

public struct KeyboardShortcutSpec: Codable, Equatable {
    public var key: String
    public var control = true
    public var option = true
    public var command = true
    public var shift = false
    public init(key: String) { self.key = key }
    public var display: String { "\(control ? "⌃" : "")\(option ? "⌥" : "")\(shift ? "⇧" : "")\(command ? "⌘" : "")\(key == "Space" ? "空格" : key)" }
}

public struct AppSettings: Codable, Equatable {
    public var capsuleLimit = 5
    public var historyLimit = 5
    public var automaticFormatting = true
    public var recordImages = true
    public var recordFiles = false
    public var imageFormat = "png"
    public var appearance = "system"
    public var shortcuts = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0.rawValue, KeyboardShortcutSpec(key: $0.defaultKey)) })
    public init() {}
}

public struct ImageOptions: Codable, Equatable {
    public var useCapsule = true
    public var width: Double = 760
    public var scale: Double = 2
    public var fontSize: Double = 24
    public var fontName = ""
    public var foreground = RGBA(0.12, 0.15, 0.21)
    public var lineSpacing: Double = 8
    public var card = CardStyle()
    public var watermark = ""
    public var backgroundImage: Data?
    public init() {}
}

public struct PersistedState: Codable {
    public var schemaVersion = 1
    public var capsules: [FormatCapsule] = []
    public var history: [ClipboardEntry] = []
    public var activeCapsuleID: UUID?
    public var settings = AppSettings()
    public var imageOptions = ImageOptions()
    public init() {}
}

public enum CapsuleError: LocalizedError {
    case message(String)
    public var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}
