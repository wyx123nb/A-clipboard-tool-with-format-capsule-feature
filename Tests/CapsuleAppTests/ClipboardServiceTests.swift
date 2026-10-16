import XCTest
import AppKit
import CapsuleCore
@testable import CapsuleApp

final class ClipboardServiceTests: XCTestCase {
    @MainActor func fixture() throws -> (AppStore, ClipboardService, NSPasteboard, URL) {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CapsuleTests-\(UUID())")
        let store = AppStore(storage: StateStorage(directory: directory))
        let board = NSPasteboard.withUniqueName(), client = PasteboardClient(board)
        let service = ClipboardService(store: store, client: client); store.clipboard = service
        let source = NSAttributedString(string: "标题\n正文", attributes: [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.red])
        let capsule = try RichText.capture(RichText.snapshot(source), name: "测试胶囊")
        Library.addCapsule(capsule, to: &store.state)
        return (store, service, board, directory)
    }
    @MainActor func testAutomaticConversionPreservesRawHistoryAndSkipsOwnWrites() async throws {
        let (store, service, board, directory) = try fixture()
        defer { store.saveTask?.cancel(); board.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        board.clearContents(); board.setString("测试\n中文🙂", forType: .string)
        service.poll()
        XCTAssertEqual(store.state.history.count, 1)
        XCTAssertEqual(store.state.history[0].snapshot.text, "测试\n中文🙂")
        XCTAssertNil(store.state.history[0].snapshot.data(.rtf))
        XCTAssertNotNil(try service.client.read().data(.rtf))
        service.poll(); service.processCurrent()
        XCTAssertEqual(store.state.history.count, 1)
    }
    @MainActor func testOriginalAndPlainBypassAutomaticFormatting() async throws {
        let (store, service, board, directory) = try fixture()
        defer { store.saveTask?.cancel(); board.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        let source = NSAttributedString(string: "原始", attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.blue])
        let snapshot = try RichText.snapshot(source)
        let original = try service.transformed(snapshot, mode: .original)
        XCTAssertEqual(original, snapshot)
        try service.writeInternal(original); service.poll()
        XCTAssertTrue(store.state.history.isEmpty)
        let plain = try service.transformed(snapshot, mode: .plain)
        try service.writeInternal(plain); service.poll()
        XCTAssertNil(try service.client.read().data(.rtf)); XCTAssertEqual(try service.client.read().text, "原始")
        XCTAssertTrue(store.state.history.isEmpty)
        let styled = try service.transformed(snapshot, mode: .capsule)
        let styledText = try RichText.read(styled)
        XCTAssertEqual((styledText.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 24)
        XCTAssertEqual(styledText.string, "原始")
    }
    @MainActor func testPauseRestoresOriginalButNeverOverwritesNewerCopy() async throws {
        let (store, service, board, directory) = try fixture()
        defer { store.saveTask?.cancel(); board.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        board.clearContents(); board.setString("第一条", forType: .string); service.poll()
        XCTAssertNotNil(try service.client.read().data(.rtf))
        store.setAutomatic(false)
        XCTAssertNil(try service.client.read().data(.rtf)); XCTAssertEqual(try service.client.read().text, "第一条")
        store.setAutomatic(true)
        board.clearContents(); board.setString("第二条", forType: .string); service.poll()
        board.clearContents(); board.setString("用户刚复制", forType: .string)
        service.restoreOriginalIfOwned()
        XCTAssertEqual(try service.client.read().text, "用户刚复制")
    }
    @MainActor func testSwitchCapsuleReusesOriginalAndDoesNotAddHistory() async throws {
        let (store, service, board, directory) = try fixture()
        defer { store.saveTask?.cancel(); board.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        board.clearContents(); board.setString("原始内容", forType: .string); service.poll()
        let source = NSAttributedString(string: "新模板", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let capsule = try RichText.capture(RichText.snapshot(source), name: "小字号")
        store.state.capsules.append(capsule); store.select(capsule)
        let content = try RichText.read(service.client.read())
        XCTAssertEqual(content.string, "原始内容")
        XCTAssertEqual((content.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 13)
        XCTAssertEqual(store.state.history.count, 1)
    }
    @MainActor func testBusyTransactionDefersPollingAndRecordsAfterward() async throws {
        let (store, service, board, directory) = try fixture()
        defer { store.saveTask?.cancel(); board.releaseGlobally(); try? FileManager.default.removeItem(at: directory) }
        service.busy = true; board.clearContents(); board.setString("事务期间的新内容", forType: .string); service.poll()
        XCTAssertTrue(store.state.history.isEmpty)
        service.busy = false; service.poll()
        XCTAssertEqual(store.state.history.first?.snapshot.text, "事务期间的新内容")
    }
}
