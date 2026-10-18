import XCTest
import AppKit
import CapsuleCore
@testable import CapsuleApp

@MainActor private final class SelectionFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SelectionTests-\(UUID())")
    let board = NSPasteboard.withUniqueName()
    let store: AppStore
    let service: ClipboardService
    var frontmost: pid_t? = 101
    var permission = true
    var copies = 0
    var pauses = 0
    var reads = 0
    var onCopy: (() -> Void)?
    var onActivate: ((pid_t) -> Void)?
    var onPause: ((Int) -> Void)?
    var onRead: ((Int, ClipboardSnapshot) -> ClipboardSnapshot)?
    var captured: ClipboardSnapshot?

    init() {
        _ = NSApplication.shared
        store = AppStore(storage: StateStorage(directory: directory))
        board.setString("原剪贴板", forType: .string)
        service = ClipboardService(store: store, client: PasteboardClient(board))
        store.clipboard = service
        service.selectionEnvironment = SelectionEnvironment(
            hasPermission: { [unowned self] in permission },
            targetPID: { 101 },
            frontmostPID: { [unowned self] in frontmost },
            activate: { [unowned self] in
                if let onActivate { onActivate($0) } else { frontmost = $0 }
            },
            sendCopy: { [unowned self] in
                copies += 1
                if let onCopy { onCopy() } else { write("目标选区") }
            },
            readClipboard: { [unowned self] in
                reads += 1
                let snapshot = try service.client.read()
                return onRead?(reads, snapshot) ?? snapshot
            },
            pause: { [unowned self] _ in pauses += 1; onPause?(pauses) }
        )
    }

    func write(_ text: String) { board.clearContents(); board.setString(text, forType: .string) }
    func run() async { await service.readSelection { [unowned self] in captured = $0 }?.value }
    func cleanup() {
        store.saveTask?.cancel()
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }
}

final class SelectionTransactionTests: XCTestCase {
    @MainActor func testSuccessfulSelectionRestoresBackupWithoutAddingHistory() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        await fixture.run()
        XCTAssertEqual(fixture.captured?.text, "目标选区")
        XCTAssertEqual(fixture.board.string(forType: .string), "原剪贴板")
        XCTAssertTrue(fixture.store.state.history.isEmpty)
        XCTAssertFalse(fixture.service.busy)
    }

    @MainActor func testPrivateBackupCancelsBeforeCopyAndPreservesOriginalBytes() async {
        for marker in PasteboardSafety.concealedTypes {
            let fixture = SelectionFixture(); defer { fixture.cleanup() }
            let item = NSPasteboardItem()
            item.setString("虚构的私密测试内容", forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
            fixture.board.clearContents(); fixture.board.writeObjects([item])
            await fixture.run()
            XCTAssertEqual(fixture.copies, 0)
            XCTAssertNil(fixture.captured)
            XCTAssertEqual(fixture.board.string(forType: .string), "虚构的私密测试内容")
            XCTAssertTrue(fixture.board.types?.contains(NSPasteboard.PasteboardType(marker)) == true)
        }
    }

    @MainActor func testChangedClipboardDuringBackupReadCancelsWithoutCopying() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onRead = { read, snapshot in
            if read == 1 { fixture.write("备份读取期间的新内容") }
            return snapshot
        }
        await fixture.run()
        XCTAssertEqual(fixture.copies, 0)
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "备份读取期间的新内容")
    }

    @MainActor func testCopyFromAnotherForegroundApplicationIsNeverCapturedOrOverwritten() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onCopy = {}
        fixture.onPause = { count in
            if count == 1 { fixture.frontmost = 202; fixture.write("用户在另一应用复制") }
        }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "用户在另一应用复制")
    }

    @MainActor func testIndependentCopyKeyDuringWaitCancelsSelection() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onCopy = {}
        fixture.onPause = { count in
            if count == 1 { fixture.service.copyKeyPressed(); fixture.write("用户主动复制的新内容") }
        }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "用户主动复制的新内容")
    }

    @MainActor func testCopyKeyDuringActivationCancelsBeforeSyntheticCopy() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.frontmost = 202
        fixture.onActivate = { _ in }
        fixture.onCopy = {}
        fixture.onPause = { count in
            if count == 1 {
                // The user's copy command arrives before that app publishes its data.
                fixture.service.copyKeyPressed()
                fixture.frontmost = 101
            } else if count == 2 { fixture.write("用户延迟发布的新内容") }
        }
        await fixture.run()
        XCTAssertEqual(fixture.copies, 0, "Do not send another copy after a user copy interrupted activation")
        XCTAssertNil(fixture.captured)
        // A cancelled transaction must not have entered the copy-wait phase at all.
        XCTAssertEqual(fixture.board.string(forType: .string), "原剪贴板")
    }

    @MainActor func testDelayedActivationWithoutUserInterruptionStillCapturesSelection() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.frontmost = 202
        fixture.onActivate = { _ in }
        fixture.onPause = { count in if count == 3 { fixture.frontmost = 101 } }
        await fixture.run()
        XCTAssertEqual(fixture.captured?.text, "目标选区")
        XCTAssertEqual(fixture.board.string(forType: .string), "原剪贴板")
    }

    @MainActor func testFocusLossThenReturnStillCancelsSelection() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onCopy = {}
        fixture.onPause = { count in
            if count == 1 {
                fixture.service.applicationActivated(202)
                fixture.write("切换应用后复制的新内容")
                fixture.service.applicationActivated(101)
            }
        }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "切换应用后复制的新内容")
    }

    @MainActor func testFocusLossAfterReadPreservesSelectedClipboardWithoutCompletion() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onPause = { _ in fixture.frontmost = 202 }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "目标选区")
    }

    @MainActor func testConcealedSelectionIsNotCapturedOrReplaced() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onCopy = {
            let item = NSPasteboardItem()
            item.setString("虚构的私密选区", forType: .string)
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            fixture.board.clearContents(); fixture.board.writeObjects([item])
        }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "虚构的私密选区")
    }

    @MainActor func testPermissionDenialDoesNotReadOrRewriteClipboard() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.permission = false
        await fixture.run()
        XCTAssertEqual(fixture.copies, 0)
        XCTAssertEqual(fixture.reads, 0)
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "原剪贴板")
        XCTAssertFalse(fixture.service.busy)
    }

    @MainActor func testClipboardChangedDuringSelectionReadIsNotAccepted() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onRead = { read, snapshot in
            if read == 2 { fixture.write("选区读取期间的新内容") }
            return snapshot
        }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "选区读取期间的新内容")
    }

    @MainActor func testNewCopyDuringSettlingIsPreserved() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onPause = { _ in fixture.write("确认期间的新内容") }
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.board.string(forType: .string), "确认期间的新内容")
    }

    @MainActor func testDelayedTargetCopyIsCapturedAndBackupRestored() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        fixture.onCopy = {}
        fixture.onPause = { count in if count == 4 { fixture.write("稍晚到达的目标选区") } }
        await fixture.run()
        XCTAssertEqual(fixture.captured?.text, "稍晚到达的目标选区")
        XCTAssertEqual(fixture.board.string(forType: .string), "原剪贴板")
    }

    @MainActor func testCopyTimeoutDoesNotCreateASelectionOrRewriteClipboard() async {
        let fixture = SelectionFixture(); defer { fixture.cleanup() }
        let version = fixture.service.client.version
        fixture.onCopy = {}
        await fixture.run()
        XCTAssertNil(fixture.captured)
        XCTAssertEqual(fixture.service.client.version, version)
        XCTAssertFalse(fixture.service.busy)
    }
}
