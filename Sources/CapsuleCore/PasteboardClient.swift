import AppKit

public final class PasteboardClient {
    public static let internalType = NSPasteboard.PasteboardType("app.formatcapsule.internal")
    public let pasteboard: NSPasteboard
    public init(_ pasteboard: NSPasteboard = .general) { self.pasteboard = pasteboard }
    public var version: Int { pasteboard.changeCount }
    public func read() throws -> ClipboardSnapshot {
        var items: [ClipboardItem] = [], totalBytes = 0
        for item in pasteboard.pasteboardItems ?? [] {
            var values: [String: Data] = [:]
            if item.types.contains(where: { ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].contains($0.rawValue) }) {
                return ClipboardSnapshot(items: [ClipboardItem(["org.nspasteboard.ConcealedType": Data()])])
            }
            for type in item.types where type != Self.internalType {
                guard let data = item.data(forType: type) else { continue }
                totalBytes += data.count
                guard totalBytes <= 32 * 1024 * 1024 else { throw CapsuleError.message("此次复制超过 32 MB，已跳过记录与转换。") }
                values[type.rawValue] = data
            }
            if !values.isEmpty { items.append(ClipboardItem(values)) }
        }
        return ClipboardSnapshot(items: items)
    }
    @discardableResult
    public func write(_ snapshot: ClipboardSnapshot, ifUnchanged expected: Int? = nil) -> Int? {
        if let expected, version != expected { return nil }
        let items: [NSPasteboardItem] = snapshot.items.map { value in
            let item = NSPasteboardItem()
            for (type, data) in value.representations { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            item.setData(Data("1".utf8), forType: Self.internalType)
            return item
        }
        pasteboard.clearContents()
        guard items.isEmpty || pasteboard.writeObjects(items) else { return nil }
        return version
    }
}
