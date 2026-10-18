import AppKit

public enum RichText {
    public static func read(_ snapshot: ClipboardSnapshot) throws -> NSAttributedString {
        for (type, documentType) in [(NSPasteboard.PasteboardType.rtfd, NSAttributedString.DocumentType.rtfd), (.rtf, .rtf), (.html, .html)] {
            guard var data = snapshot.data(type) else { continue }
            var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: documentType]
            if type == .html {
                // Decode before sanitizing; undecodable bytes must never reach the HTML importer.
                guard let html = decodeHTML(data) else { continue }
                data = Data(sanitize(html).utf8)
                // Source charset declarations must not reinterpret the canonical UTF-8 bytes.
                options[.characterEncoding] = String.Encoding.utf8.rawValue
            }
            if let result = try? NSAttributedString(data: data, options: options, documentAttributes: nil), result.length > 0 { return result }
        }
        if let data = snapshot.data(.string), let text = String(data: data, encoding: .utf8) { return NSAttributedString(string: text) }
        throw CapsuleError.message("剪贴板中没有可读取的文本。")
    }

    private static func decodeHTML(_ data: Data) -> String? {
        // Check UTF-32 first because its little-endian BOM begins with the UTF-16 BOM.
        let encodings: [([UInt8], String.Encoding)] = [
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian),
            ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian),
            ([0xEF, 0xBB, 0xBF], .utf8)
        ]
        let signature = encodings.first { data.starts(with: $0.0) }
        let bytes = signature.map { Data(data.dropFirst($0.0.count)) } ?? data
        guard let text = String(data: bytes, encoding: signature?.1 ?? .utf8),
              !text.utf16.contains(0) else { return nil }
        return text
    }

    /// No web views or remote resources are loaded while importing clipboard HTML.
    public static func sanitize(_ html: String) -> String {
        var value = html
        for pattern in [
            "(?is)<(script|iframe|object|embed|video|audio)[^>]*>.*?</\\1\\s*>",
            "(?is)<(script|iframe|object|embed|link|img|base)[^>]*>",
            "(?is)@import[^;]*;", "(?is)url\\s*\\([^)]*\\)",
            "(?is)\\s(?:src|srcset|href|on[a-z]+)\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)"
        ] { value = value.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
        return value
    }

    public static func capture(_ snapshot: ClipboardSnapshot, name: String) throws -> FormatCapsule {
        guard snapshot.hasRichText else { throw CapsuleError.message("选区只有纯文本，源应用没有提供格式。请从富文本编辑器复制，或从富文本历史刷取。") }
        let attributed = try read(snapshot)
        guard attributed.length > 0 else { throw CapsuleError.message("选区为空，未创建胶囊。") }
        let data = try attributed.data(from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        var capsule = FormatCapsule(name: name, templateRTF: data)
        if let rtf = snapshot.data(.rtf), let raw = String(data: rtf, encoding: .ascii) {
            capsule.fontWarnings = missingFonts(inRTF: raw)
        }
        if let htmlData = snapshot.data(.html), let html = String(data: htmlData, encoding: .utf8) { capsule.card = cardStyle(from: html) }
        return capsule
    }

    /// Paragraph ranges in UTF-16 coordinates, each including its trailing newline.
    /// Iterates the UTF-16 view directly to avoid per-character String allocation.
    public static func paragraphs(_ text: String) -> [NSRange] {
        var result: [NSRange] = [], start = 0, offset = 0
        let utf16 = text.utf16
        var index = utf16.startIndex
        while index < utf16.endIndex {
            let unit = utf16[index]
            if UTF16.isLeadSurrogate(unit) {
                // Surrogate pairs are never newline characters; skip both units.
                offset += 2
                index = utf16.index(index, offsetBy: 2)
                continue
            }
            offset += 1
            index = utf16.index(after: index)
            // CRLF is a single paragraph separator, including on otherwise blank lines.
            if unit == 0x0D, index < utf16.endIndex, utf16[index] == 0x0A {
                offset += 1
                index = utf16.index(after: index)
            }
            if let scalar = Unicode.Scalar(UInt32(unit)), Character(scalar).isNewline {
                result.append(NSRange(location: start, length: offset - start)); start = offset
            }
        }
        result.append(NSRange(location: start, length: offset - start))
        return result
    }

    public static func apply(_ capsule: FormatCapsule, to text: String) throws -> NSAttributedString {
        let source = capsule.attributedText
        guard source.length > 0 else { throw CapsuleError.message("胶囊模板无法读取，请重新刷取格式。") }
        // The artificial trailing empty paragraph is not a template body style.
        var sourceParagraphs = paragraphs(source.string)
        if sourceParagraphs.count > 1 && sourceParagraphs.last?.length == 0 { sourceParagraphs.removeLast() }
        let result = NSMutableAttributedString(string: text)
        let input = text as NSString
        let sourceText = source.string as NSString
        // Cache by template paragraph, so repeatedly using the final body paragraph
        // never rescans its graphemes or recomputes its mapped attributes.
        var analyses: [Int: SourceParagraphAnalysis] = [:]
        for (paragraphIndex, destinationRange) in paragraphs(text).enumerated() {
            guard destinationRange.length > 0 else { continue }
            let sourceIndex = min(paragraphIndex, sourceParagraphs.count - 1)
            let analysis: SourceParagraphAnalysis
            if let cached = analyses[sourceIndex] { analysis = cached }
            else {
                analysis = SourceParagraphAnalysis(source, text: sourceText, range: sourceParagraphs[sourceIndex])
                analyses[sourceIndex] = analysis
            }
            let characters = Array(input.substring(with: destinationRange))
            let contentCount = max(1, characters.filter { !$0.isNewline }.count)
            var destinationOffset = destinationRange.location, contentIndex = 0
            var runStart = destinationRange.location, runLength = 0, runMapped = -1
            func flushRun() {
                guard runLength > 0, runMapped >= 0 else { return }
                result.setAttributes(analysis.attributes(for: runMapped), range: NSRange(location: runStart, length: runLength))
            }
            for character in characters {
                let mappedIndex = min(analysis.offsets.count - 1, contentIndex * analysis.offsets.count / contentCount)
                let length = character.utf16.count
                if mappedIndex != runMapped {
                    flushRun()
                    runStart = destinationOffset; runLength = 0; runMapped = mappedIndex
                }
                runLength += length
                destinationOffset += length
                if !character.isNewline { contentIndex += 1 }
            }
            flushRun()
        }
        return result
    }

    private final class SourceParagraphAnalysis {
        let source: NSAttributedString
        let offsets: [Int]
        let paragraphAttributes: [NSAttributedString.Key: Any]
        var attributeCache: [Int: [NSAttributedString.Key: Any]] = [:]

        init(_ source: NSAttributedString, text: NSString, range: NSRange) {
            self.source = source
            var offsets: [Int] = [], offset = range.location
            for character in text.substring(with: range) {
                if !character.isNewline { offsets.append(offset) }
                offset += character.utf16.count
            }
            self.offsets = offsets.isEmpty ? [min(range.location, source.length - 1)] : offsets
            paragraphAttributes = source.attributes(at: min(range.location, source.length - 1), effectiveRange: nil)
        }

        func attributes(for mappedIndex: Int) -> [NSAttributedString.Key: Any] {
            if let cached = attributeCache[mappedIndex] { return cached }
            var attributes = source.attributes(at: offsets[mappedIndex], effectiveRange: nil)
            attributes.removeValue(forKey: .attachment); attributes.removeValue(forKey: .link)
            if let style = paragraphAttributes[.paragraphStyle] { attributes[.paragraphStyle] = style }
            if let font = attributes[.font] as? NSFont, NSFont(name: font.fontName, size: font.pointSize) == nil {
                attributes[.font] = NSFont.systemFont(ofSize: font.pointSize)
            }
            attributeCache[mappedIndex] = attributes
            return attributes
        }
    }

    public static func snapshot(_ attributed: NSAttributedString) throws -> ClipboardSnapshot {
        let range = NSRange(location: 0, length: attributed.length)
        var values: [String: Data] = [NSPasteboard.PasteboardType.string.rawValue: Data(attributed.string.utf8)]
        for (type, format) in [(NSPasteboard.PasteboardType.rtf, NSAttributedString.DocumentType.rtf), (.html, .html)] {
            values[type.rawValue] = try attributed.data(from: range, documentAttributes: [.documentType: format])
        }
        return ClipboardSnapshot(items: [ClipboardItem(values)])
    }

    public static func plain(_ string: String) -> ClipboardSnapshot {
        ClipboardSnapshot(items: [ClipboardItem([NSPasteboard.PasteboardType.string.rawValue: Data(string.utf8)])])
    }

    public static func fontSummary(_ capsule: FormatCapsule) -> String {
        let text = capsule.attributedText
        guard text.length > 0 else { return "模板不可读取" }
        var names: [String] = []
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let font = value as? NSFont { let name = "\(font.displayName ?? font.fontName) · \(Int(font.pointSize)) pt"; if !names.contains(name) { names.append(name) } }
        }
        return names.prefix(3).joined(separator: " / ")
    }

    public static func missingFonts(inRTF text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\\f\d+(?:\\[a-z]+-?\d*\s*)*\s+([^\\;{}]+);"#) else { return [] }
        let installed = Set(NSFontManager.shared.availableFontFamilies.map { $0.lowercased() })
        let raw = text as NSString
        var missing: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: raw.length)) {
            let name = raw.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.hasPrefix("."), !installed.contains(name.lowercased()), NSFont(name: name, size: 12) == nil, !missing.contains(name) { missing.append(name) }
        }
        return missing
    }

    public static func cardStyle(from html: String) -> CardStyle {
        var style = CardStyle()
        func css(_ key: String) -> String? {
            let pattern = "(?i)(?<![a-z-])" + NSRegularExpression.escapedPattern(for: key) + "\\s*:\\s*([^;\"'}]+)"
            guard let range = html.range(of: pattern, options: .regularExpression) else { return nil }
            return html[range].split(separator: ":", maxSplits: 1).last.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        func number(_ key: String) -> Double? {
            guard let value = css(key), let range = value.range(of: "[0-9]+(?:\\.[0-9]+)?", options: .regularExpression) else { return nil }
            return Double(value[range])
        }
        if let value = css("background-color"), let color = color(value) { style.background = RGBA(color) }
        if let value = number("padding") { style.padding = min(160, value) }
        if let value = number("border-radius") { style.cornerRadius = min(100, value) }
        if let value = number("border-width") ?? number("border") { style.borderWidth = min(12, value) }
        if let value = css("border-color"), let color = color(value) { style.borderColor = RGBA(color) }
        if let value = css("box-shadow") {
            let values = value.components(separatedBy: .whitespaces).compactMap { Double($0.replacingOccurrences(of: "px", with: "")) }
            if values.count >= 3 { style.shadow = min(40, max(0, values[2])) }
        }
        return style
    }

    static func color(_ value: String) -> NSColor? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") {
            var hex = String(value.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let number = UInt32(hex, radix: 16) else { return nil }
            return NSColor(srgbRed: Double((number >> 16) & 255) / 255, green: Double((number >> 8) & 255) / 255, blue: Double(number & 255) / 255, alpha: 1)
        }
        if value.lowercased().hasPrefix("rgb") {
            let numbers = value.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            if numbers.count >= 3 { return NSColor(srgbRed: numbers[0] / 255, green: numbers[1] / 255, blue: numbers[2] / 255, alpha: numbers.count > 3 ? numbers[3] : 1) }
        }
        return ["white": NSColor.white, "black": .black, "red": .red, "blue": .blue, "transparent": .clear][value.lowercased()]
    }
}
