import XCTest
import AppKit
@testable import CapsuleCore

final class CapsuleCoreTests: XCTestCase {
    override func setUp() { super.setUp(); _ = NSApplication.shared }

    func template(_ string: String = "标题\n正文", date: Date = Date()) throws -> FormatCapsule {
        let result = NSMutableAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black])
        if result.length >= 2 { result.addAttributes([.font: NSFont.boldSystemFont(ofSize: 30), .foregroundColor: NSColor.systemBlue], range: NSRange(location: 0, length: 2)) }
        let data = try result.data(from: NSRange(location: 0, length: result.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return FormatCapsule(name: string, templateRTF: data, createdAt: date)
    }
    func testFIFOUsesCreationTimeAfterReordering() throws {
        var state = PersistedState()
        for index in 0..<5 { Library.addCapsule(try template("模板\(index)", date: Date(timeIntervalSince1970: Double(index))), to: &state) }
        state.capsules.reverse()
        let removed = Library.addCapsule(try template("模板5", date: Date(timeIntervalSince1970: 5)), to: &state)
        XCTAssertEqual(removed, "模板0"); XCTAssertEqual(state.capsules.count, 5)
        XCTAssertEqual(state.capsules.last?.id, state.activeCapsuleID)
    }
    func testParagraphMappingRepeatsLastBodyAndPreservesText() throws {
        let capsule = try template()
        let input = "新的标题\n第一段正文\n最后一段👨‍👩‍👧‍👦\n"
        let output = try RichText.apply(capsule, to: input)
        XCTAssertEqual(output.string, input)
        let ranges = RichText.paragraphs(input)
        XCTAssertEqual((output.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 30)
        for range in ranges.dropFirst() where range.length > 0 {
            XCTAssertEqual((output.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize, 18)
        }
    }
    func testMixedStylesMapByGraphemesNotUTF16() throws {
        let source = NSMutableAttributedString(string: "ABCD", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        source.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 2))
        source.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 2, length: 2))
        let capsule = FormatCapsule(name: "混合", templateRTF: try source.data(from: NSRange(location: 0, length: 4), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]))
        let text = "中👨‍👩‍👧‍👦e\u{301}QRS"
        let output = try RichText.apply(capsule, to: text)
        XCTAssertEqual(output.string, text)
        var offset = 0
        for (index, character) in text.enumerated() {
            let expected = index < 3 ? NSColor.red : .blue
            for location in offset..<(offset + String(character).utf16.count) {
                let color = output.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor
                XCTAssertEqual(color?.usingColorSpace(.sRGB)?.redComponent ?? -1, expected.usingColorSpace(.sRGB)!.redComponent, accuracy: 0.02)
            }
            offset += String(character).utf16.count
        }
    }
    func testBlankLinesCRLFAndEmptyInputArePreserved() throws {
        let capsule = try template("\n正文\n")
        for input in ["", "\n", "\n\n", "甲\r\n\r\n乙", "甲\u{2028}乙\u{2029}丙", "👨‍👩‍👧‍👦"] {
            XCTAssertEqual(try RichText.apply(capsule, to: input).string, input)
        }
    }
    func testListsAndParagraphStylesDoNotInsertNumberingText() throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right; paragraph.lineSpacing = 9; paragraph.paragraphSpacing = 15
        paragraph.firstLineHeadIndent = 12; paragraph.headIndent = 28
        paragraph.textLists = [NSTextList(markerFormat: .decimal, options: 0)]
        let source = NSAttributedString(string: "列表", attributes: [.font: NSFont.systemFont(ofSize: 16), .paragraphStyle: paragraph, .underlineStyle: NSUnderlineStyle.single.rawValue, .strikethroughStyle: NSUnderlineStyle.single.rawValue])
        let capsule = FormatCapsule(name: "列表", templateRTF: try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]))
        let output = try RichText.apply(capsule, to: "苹果\n香蕉")
        XCTAssertEqual(output.string, "苹果\n香蕉")
        let style = try XCTUnwrap(output.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .right); XCTAssertEqual(style.lineSpacing, 9)
        XCTAssertEqual(style.paragraphSpacing, 15); XCTAssertEqual(style.headIndent, 28)
        XCTAssertEqual(style.textLists.count, 1)
        XCTAssertEqual(output.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
    }
    func testSourceLinkAndAttachmentsAreNotAppliedToNewContent() throws {
        let source = NSAttributedString(string: "来源", attributes: [.link: URL(string: "https://example.invalid")!, .font: NSFont.systemFont(ofSize: 16)])
        let capsule = FormatCapsule(name: "链接", templateRTF: try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]))
        XCTAssertNil(try RichText.apply(capsule, to: "新文本").attribute(.link, at: 0, effectiveRange: nil))
    }
    func testPlainTextCaptureIsRejected() {
        XCTAssertThrowsError(try RichText.capture(RichText.plain("没有格式"), name: "测试"))
    }
    func testAllThreeRichClipboardRepresentationsRoundTrip() throws {
        let input = try RichText.apply(template(), to: "标题\n正文中文🙂")
        let snapshot = try RichText.snapshot(input)
        XCTAssertNotNil(snapshot.data(.rtf)); XCTAssertNotNil(snapshot.data(.html)); XCTAssertNotNil(snapshot.data(.string))
        XCTAssertEqual(try RichText.read(snapshot).string, input.string)
        XCTAssertEqual(snapshot.text, input.string)
    }
    func testHTMLSanitizationRemovesRemoteResourcesAndScripts() {
        let html = "<script>alert(1)</script><link href='https://bad.invalid/x'><p style='color:red;background:url(https://bad.invalid/a)'>正文</p><img src='https://bad.invalid/img'><style>@import 'x';</style>"
        let cleaned = RichText.sanitize(html)
        XCTAssertFalse(cleaned.contains("bad.invalid")); XCTAssertFalse(cleaned.contains("alert(1)")); XCTAssertFalse(cleaned.contains("@import"))
        XCTAssertTrue(cleaned.contains("color:red")); XCTAssertTrue(cleaned.contains("正文"))
    }
    func testCardCSSExtraction() {
        let card = RichText.cardStyle(from: "<div style='background-color: #ff0000; padding: 24px; border-radius: 18px; border-width: 2px; box-shadow: 0px 3px 16px #000;'>示例</div>")
        XCTAssertEqual(card.background.red, 1); XCTAssertEqual(card.background.green, 0)
        XCTAssertEqual(card.padding, 24); XCTAssertEqual(card.cornerRadius, 18); XCTAssertEqual(card.borderWidth, 2); XCTAssertEqual(card.shadow, 16)
    }
    func testPinnedEntriesAreCountedAndNeverEvicted() {
        var state = PersistedState()
        for value in 0..<5 { Library.record(RichText.plain("\(value)"), source: "测试", in: &state) }
        state.history[4].pinned = true
        Library.record(RichText.plain("新的"), source: nil, in: &state)
        XCTAssertEqual(state.history.count, 5)
        XCTAssertTrue(state.history.contains { $0.snapshot.text == "0" && $0.pinned })
        XCTAssertFalse(state.history.contains { $0.snapshot.text == "1" })
        for index in state.history.indices { state.history[index].pinned = true }
        if case .allPinned = Library.record(RichText.plain("不收录"), source: nil, in: &state) {} else { XCTFail("All pinned history must reject new entries") }
        XCTAssertEqual(state.history.count, 5)
    }
    func testConsecutiveDuplicatesUpdateTimestampWithoutLosingPin() {
        var state = PersistedState()
        let snapshot = RichText.plain("重复")
        Library.record(snapshot, source: "A", in: &state); state.history[0].pinned = true
        let id = state.history[0].id
        Library.record(snapshot, source: "B", in: &state)
        XCTAssertEqual(state.history.count, 1); XCTAssertEqual(state.history[0].id, id)
        XCTAssertTrue(state.history[0].pinned); XCTAssertEqual(state.history[0].sourceApplication, "B")
    }
    func testResizeRejectsTooManyPinnedEntriesWithoutChanges() throws {
        var state = PersistedState()
        for value in 0..<5 { Library.record(RichText.plain("\(value)"), source: nil, in: &state) }
        for index in state.history.indices { state.history[index].pinned = true }
        XCTAssertThrowsError(try Library.resize(&state, capsules: 3, history: 2))
        XCTAssertEqual(state.settings.historyLimit, 5); XCTAssertEqual(state.history.count, 5)
        state.history[2].pinned = false; state.history[3].pinned = false; state.history[4].pinned = false
        try Library.resize(&state, capsules: 3, history: 2)
        XCTAssertEqual(state.history.count, 2); XCTAssertTrue(state.history.allSatisfy(\.pinned))
    }
    func testConcealedAndDisabledFilesAreNotRecorded() {
        var state = PersistedState()
        let secret = ClipboardSnapshot(items: [ClipboardItem(["org.nspasteboard.ConcealedType": Data(), NSPasteboard.PasteboardType.string.rawValue: Data("secret".utf8)])])
        Library.record(secret, source: nil, in: &state)
        let file = ClipboardSnapshot(items: [ClipboardItem([NSPasteboard.PasteboardType.fileURL.rawValue: Data("file:///tmp/file.txt".utf8)])])
        Library.record(file, source: nil, in: &state); XCTAssertTrue(state.history.isEmpty)
        state.settings.recordFiles = true; Library.record(file, source: nil, in: &state)
        XCTAssertEqual(state.history.count, 1); XCTAssertEqual(state.history[0].snapshot.kind, .file)
    }
    func testPersistenceRestoresTemplatesSettingsPinsAndActiveID() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = StateStorage(directory: directory)
        var state = PersistedState(); Library.addCapsule(try template(), to: &state)
        Library.record(RichText.plain("持久化中文🙂"), source: "测试", in: &state); state.history[0].pinned = true
        state.settings.automaticFormatting = false; state.imageOptions.watermark = "水印"
        try storage.save(state)
        let restored = try storage.load()
        XCTAssertEqual(restored.capsules, state.capsules); XCTAssertEqual(restored.activeCapsuleID, state.activeCapsuleID)
        XCTAssertEqual(restored.history, state.history); XCTAssertEqual(restored.settings, state.settings); XCTAssertEqual(restored.imageOptions, state.imageOptions)
    }
    func testCorruptDataIsNotOverwrittenByLoad() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storage = StateStorage(directory: directory), bad = Data("broken".utf8)
        try bad.write(to: storage.fileURL)
        XCTAssertThrowsError(try storage.load()); XCTAssertEqual(try Data(contentsOf: storage.fileURL), bad)
    }
    func testConditionalPasteboardWritePreservesNewerUserCopy() throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let client = PasteboardClient(pasteboard)
        let version = try XCTUnwrap(client.write(RichText.plain("旧内容")))
        pasteboard.clearContents(); pasteboard.setString("用户新复制", forType: .string)
        XCTAssertNil(client.write(RichText.plain("恢复旧内容"), ifUnchanged: version))
        XCTAssertEqual(try client.read().text, "用户新复制")
    }
    func testPasteboardWritesPreserveOriginalRepresentationsAndHideMarker() throws {
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        let client = PasteboardClient(pasteboard)
        let snapshot = try RichText.snapshot(RichText.apply(template(), to: "原样\n粘贴"))
        XCTAssertNotNil(client.write(snapshot))
        let restored = try client.read()
        for (type, data) in snapshot.items[0].representations { XCTAssertEqual(restored.items[0].representations[type], data) }
        XCTAssertNil(restored.items[0].representations[PasteboardClient.internalType.rawValue])
        XCTAssertTrue(pasteboard.types?.contains(PasteboardClient.internalType) == true)
    }
    func testImageDimensionsEncodingLongTextAndSafetyLimit() throws {
        var options = ImageOptions(); options.width = 600; options.scale = 2; options.card.shadow = 0; options.watermark = "格式胶囊"
        let short = try ImageRenderer.render(text: "中文与 Emoji 👨‍👩‍👧‍👦\n第二行", capsule: nil, options: options)
        XCTAssertEqual(short.bitmap.pixelsWide, 1200)
        XCTAssertNotNil(NSImage(data: try short.data(format: "png"))); XCTAssertNotNil(NSImage(data: try short.data(format: "jpg")))
        let long = try ImageRenderer.render(text: String(repeating: "一段完整的中文长文本，自动换行，不截断。\n", count: 50), capsule: nil, options: options)
        XCTAssertGreaterThan(long.bitmap.pixelsHigh, short.bitmap.pixelsHigh)
        XCTAssertThrowsError(try ImageRenderer.render(text: String(repeating: "长文本\n", count: 5000), capsule: nil, options: options))
    }
    func testGenerateVisualVerificationArtifacts() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/verification")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var options = ImageOptions(); options.width = 760; options.watermark = "格式胶囊 · 仅在本机"
        let text = "把喜欢的格式，收进一枚胶囊。\n\n标题、正文和混合样式，各自有序。\n中文与表情 👨‍👩‍👧‍👦 都应完整保留。\n\n这是最后一行：不裁切、不丢字。"
        let rendered = try ImageRenderer.render(text: text, capsule: nil, options: options)
        try rendered.data(format: "png").write(to: directory.appendingPathComponent("text-card.png"))
        options.card.background = RGBA(0.08, 0.11, 0.18); options.foreground = RGBA(0.95, 0.96, 0.99)
        try ImageRenderer.render(text: text, capsule: nil, options: options).data(format: "png").write(to: directory.appendingPathComponent("text-card-dark.png"))
        try rendered.data(format: "jpg").write(to: directory.appendingPathComponent("text-card.jpg"))
    }
}
