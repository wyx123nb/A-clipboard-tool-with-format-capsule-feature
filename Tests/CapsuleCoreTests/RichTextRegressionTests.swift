import XCTest
import AppKit
@testable import CapsuleCore

final class RichTextRegressionTests: XCTestCase {
    override func setUp() { super.setUp(); _ = NSApplication.shared }

    private func capsule(_ source: NSAttributedString) throws -> FormatCapsule {
        FormatCapsule(name: "Regression", templateRTF: try source.data(
            from: NSRange(location: 0, length: source.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]))
    }

    private func htmlSnapshot(_ data: Data, fallback: String? = nil) -> ClipboardSnapshot {
        var representations = [NSPasteboard.PasteboardType.html.rawValue: data]
        if let fallback { representations[NSPasteboard.PasteboardType.string.rawValue] = Data(fallback.utf8) }
        return ClipboardSnapshot(items: [ClipboardItem(representations)])
    }

    func testCRLFIsOneParagraphSeparatorWithBlankLinesAndEmoji() {
        let text = "甲👨‍👩‍👧‍👦\r\n\r\n乙\n丙\r丁\u{2028}戊\u{2029}"
        let expected = ["甲👨‍👩‍👧‍👦\r\n", "\r\n", "乙\n", "丙\r", "丁\u{2028}", "戊\u{2029}", ""]
        let raw = text as NSString
        XCTAssertEqual(RichText.paragraphs(text).map { raw.substring(with: $0) }, expected)
    }

    func testCRLFDestinationKeepsParagraphAndGraphemeStyles() throws {
        let source = NSMutableAttributedString(string: "AB\n\nCD\nEF", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        for (index, range) in RichText.paragraphs(source.string).enumerated() {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = CGFloat(10 + index)
            source.addAttribute(.paragraphStyle, value: style, range: range)
            source.addAttribute(.foregroundColor, value: index == 0 ? NSColor.red : NSColor.blue, range: range)
        }
        source.addAttribute(.foregroundColor, value: NSColor.green, range: NSRange(location: 1, length: 1))
        let input = "👨‍👩‍👧‍👦Z\r\n\r\n中🙂\n末\r尾"
        let output = try RichText.apply(capsule(source), to: input)
        XCTAssertEqual(output.string, input)
        let expectedParagraphs = ["👨‍👩‍👧‍👦Z\r\n", "\r\n", "中🙂\n", "末\r", "尾"]
        var location = 0
        for (index, paragraph) in expectedParagraphs.enumerated() {
            for offset in location..<(location + paragraph.utf16.count) {
                let style = output.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle
                XCTAssertEqual(style?.paragraphSpacing, CGFloat(10 + min(index, 3)), "paragraph \(index), UTF16 offset \(offset)")
            }
            location += paragraph.utf16.count
        }
        let emojiLength = "👨‍👩‍👧‍👦".utf16.count
        for offset in 0..<emojiLength {
            let color = output.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
            XCTAssertEqual(color?.usingColorSpace(.sRGB)?.redComponent ?? -1, 1, accuracy: 0.02)
        }
        let secondColor = output.attribute(.foregroundColor, at: emojiLength, effectiveRange: nil) as? NSColor
        XCTAssertEqual(secondColor?.usingColorSpace(.sRGB)?.greenComponent ?? -1, 1, accuracy: 0.02)
    }

    func testHTMLReadSanitizesUTF8AndUTF16BOMVariants() throws {
        let text = "中文 café 🙂"
        // Mail links prove sanitization through real import without loading remote resources.
        let html = "<html><head><meta charset='utf-16'></head><body><a href='mailto:richtext-regression@example.invalid'><b>\(text)</b></a></body></html>"
        let variants: [(String, Data)] = [
            ("UTF8", Data(html.utf8)),
            ("UTF8 BOM", Data([0xEF, 0xBB, 0xBF]) + Data(html.utf8)),
            ("UTF16 LE BOM", Data([0xFF, 0xFE]) + html.data(using: .utf16LittleEndian)!),
            ("UTF16 BE BOM", Data([0xFE, 0xFF]) + html.data(using: .utf16BigEndian)!),
            ("UTF32 LE BOM", Data([0xFF, 0xFE, 0x00, 0x00]) + html.data(using: .utf32LittleEndian)!),
            ("UTF32 BE BOM", Data([0x00, 0x00, 0xFE, 0xFF]) + html.data(using: .utf32BigEndian)!)
        ]
        for (encoding, data) in variants {
            let output = try RichText.read(htmlSnapshot(data))
            XCTAssertEqual(output.string.trimmingCharacters(in: .whitespacesAndNewlines), text, encoding)
            output.enumerateAttribute(.link, in: NSRange(location: 0, length: output.length)) { value, _, _ in
                XCTAssertNil(value, "\(encoding) must pass through the sanitizer")
            }
            let font = try XCTUnwrap(output.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            XCTAssertTrue(NSFontManager.shared.traits(of: font).contains(.boldFontMask), encoding)
        }
    }

    func testHTMLReadHonorsCanonicalUTF8DespiteLegacyDeclarations() throws {
        for declaration in ["<meta charset='windows-1252'>", "<meta http-equiv='Content-Type' content='text/html; charset=utf-16'>", "<?xml version='1.0' encoding='utf-16'?>"] {
            let html = "\(declaration)<p>中文 café 🙂</p>"
            let output = try RichText.read(htmlSnapshot(Data(html.utf8)))
            XCTAssertEqual(output.string.trimmingCharacters(in: .whitespacesAndNewlines), "中文 café 🙂", declaration)
        }
    }

    func testUndecodableHTMLFallsBackToPlainText() throws {
        // Invalid Unicode and unmarked UTF16: never forward undecoded bytes to AppKit's HTML importer.
        let malformed: [Data] = [
            Data([0xFF]) + Data("<p>unsafe decoded HTML</p>".utf8),
            Data([0xFF, 0xFE, 0x00, 0xD8, 0x3C]),
            "<a href='mailto:regression@example.invalid'>unmarked UTF16</a>".data(using: .utf16LittleEndian)!
        ]
        for data in malformed {
            XCTAssertEqual(try RichText.read(htmlSnapshot(data, fallback: "安全回退🙂")).string, "安全回退🙂")
            XCTAssertThrowsError(try RichText.read(htmlSnapshot(data)))
        }
    }

    func testLongTemplateRepeatedParagraphsPreserveStylesWithinBudget() throws {
        let source = NSMutableAttributedString(string: String(repeating: "A", count: 20_000), attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.red])
        source.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 10_000, length: 10_000))
        let template = try capsule(source)
        let input = String(repeating: "👩‍💻Z\n", count: 3_000)
        let start = ProcessInfo.processInfo.systemUptime
        let output = try RichText.apply(template, to: input)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("RichText repeated long-template apply: \(elapsed) seconds")
        XCTAssertLessThan(elapsed, 3.0, "Analyze the reused source paragraph once per apply call")
        XCTAssertEqual(output.string, input)
        for range in RichText.paragraphs(input) where range.length > 0 {
            let first = output.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
            let second = output.attribute(.foregroundColor, at: range.location + "👩‍💻".utf16.count, effectiveRange: nil) as? NSColor
            XCTAssertEqual(first?.usingColorSpace(.sRGB)?.redComponent ?? -1, 1, accuracy: 0.02)
            XCTAssertEqual(second?.usingColorSpace(.sRGB)?.blueComponent ?? -1, 1, accuracy: 0.02)
        }
    }
}
