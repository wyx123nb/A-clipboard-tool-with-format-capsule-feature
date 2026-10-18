import XCTest
import AppKit
import CapsuleCore
import Combine
@testable import CapsuleApp

final class BackgroundWorkTests: XCTestCase {
    private func temporaryStorage() -> StateStorage {
        StateStorage(directory: FileManager.default.temporaryDirectory.appendingPathComponent("BackgroundWorkTests-\(UUID())"))
    }

    @MainActor func testAutosaveRunsEncodingAndIOOffMainThread() async throws {
        let storage = temporaryStorage()
        defer { try? FileManager.default.removeItem(at: storage.fileURL.deletingLastPathComponent()) }
        let saved = expectation(description: "background save")
        let store = AppStore(storage: storage, saveOperation: { state in
            XCTAssertFalse(Thread.isMainThread, "JSON encoding and disk writes must not block UI")
            try storage.save(state)
            saved.fulfill()
        })
        store.state.imageOptions.watermark = "latest fixture"
        await fulfillment(of: [saved], timeout: 5)
        store.saveTask?.cancel()
        XCTAssertEqual(try storage.load().imageOptions.watermark, "latest fixture")
    }

    @MainActor func testPreviewRenderingRunsOffMainThread() async {
        let finished = expectation(description: "background render")
        let published = expectation(description: "render failure published")
        let preview = ImagePreviewController(render: { _ in
            XCTAssertFalse(Thread.isMainThread, "TextKit layout and rasterization must not block UI")
            finished.fulfill()
            throw CapsuleError.message("fixture failure")
        })
        let subscription = preview.$error.compactMap { $0 }.sink { message in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(message, "fixture failure")
            published.fulfill()
        }
        preview.schedule(ImagePreviewInput(text: "fixture", capsule: nil, options: ImageOptions()))
        await fulfillment(of: [finished, published], timeout: 5)
        withExtendedLifetime(subscription) {}
        XCTAssertNil(preview.rendered)
        preview.cancel()
    }

    @MainActor func testFinalFlushDrainsOlderSaveAndPersistsLatestClear() async throws {
        let storage = temporaryStorage()
        let started = expectation(description: "old save started")
        let gate = DispatchSemaphore(value: 0)
        var calls = 0
        let store = AppStore(storage: storage, saveOperation: { state in
            XCTAssertFalse(Thread.isMainThread)
            calls += 1
            if calls == 1 {
                started.fulfill()
                XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
            }
            try storage.save(state)
        })
        defer { store.saveTask?.cancel(); try? FileManager.default.removeItem(at: storage.fileURL.deletingLastPathComponent()) }
        store.state.history = [ClipboardEntry(snapshot: ClipboardSnapshot(items: [ClipboardItem(["public.utf8-plain-text": Data("fixture".utf8)])]), sourceApplication: nil)]
        store.state.imageOptions.watermark = "old"
        await fulfillment(of: [started], timeout: 5)
        store.state.imageOptions.watermark = "latest"
        DispatchQueue.global().async { gate.signal() }
        store.clearHistory()
        XCTAssertEqual(try storage.load().imageOptions.watermark, "latest")
        XCTAssertTrue(try storage.load().history.isEmpty)
        // A later flush must still win over every pending debounced save.
        store.state.imageOptions.watermark = "final"
        store.saveNow()
        XCTAssertEqual(try storage.load().imageOptions.watermark, "final")
    }

    @MainActor func testOldAutosaveErrorCannotReplaceSuccessfulFinalFlush() async throws {
        let storage = temporaryStorage()
        let started = expectation(description: "failing save started")
        let gate = DispatchSemaphore(value: 0)
        var calls = 0
        let store = AppStore(storage: storage, saveOperation: { state in
            calls += 1
            if calls == 1 {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                throw CapsuleError.message("obsolete save failure")
            }
            try storage.save(state)
        })
        defer { store.saveTask?.cancel(); try? FileManager.default.removeItem(at: storage.fileURL.deletingLastPathComponent()) }
        store.state.imageOptions.watermark = "old"
        await fulfillment(of: [started], timeout: 5)
        store.state.imageOptions.watermark = "latest"
        DispatchQueue.global().async { gate.signal() }
        store.saveNow()
        let delivered = expectation(description: "queued error delivery drained")
        DispatchQueue.main.async { delivered.fulfill() }
        await fulfillment(of: [delivered], timeout: 5)
        XCTAssertNil(store.error)
        XCTAssertEqual(try storage.load().imageOptions.watermark, "latest")
    }

    @MainActor func testCorruptStorageIsNeverOverwrittenEvenByClearOrFlush() throws {
        let storage = temporaryStorage()
        let original = Data("{broken fixture".utf8)
        try FileManager.default.createDirectory(at: storage.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: storage.fileURL)
        defer { try? FileManager.default.removeItem(at: storage.fileURL.deletingLastPathComponent()) }
        let store = AppStore(storage: storage, saveOperation: { _ in XCTFail("Corrupt original must not be overwritten") })
        store.state.imageOptions.watermark = "changed"
        store.clearHistory()
        store.saveNow()
        XCTAssertNotNil(store.error)
        XCTAssertEqual(try Data(contentsOf: storage.fileURL), original)
    }

    @MainActor func testStalePreviewCannotPublishAndNewestCapturedInputRendersRealPNG() async throws {
        let firstStarted = expectation(description: "first renderer entered")
        let secondStarted = expectation(description: "second renderer entered")
        let firstGate = DispatchSemaphore(value: 0), secondGate = DispatchSemaphore(value: 0)
        let preview = ImagePreviewController(render: { input in
            XCTAssertFalse(Thread.isMainThread)
            if input.text == "old" {
                firstStarted.fulfill()
                XCTAssertEqual(firstGate.wait(timeout: .now() + 5), .success)
            } else {
                XCTAssertEqual(input.text, "new fixture")
                secondStarted.fulfill()
                XCTAssertEqual(secondGate.wait(timeout: .now() + 5), .success)
            }
            return try ImageRenderer.render(text: input.text, capsule: input.capsule, options: input.options)
        })
        var options = ImageOptions(); options.width = 320; options.scale = 1; options.useCapsule = false
        preview.schedule(ImagePreviewInput(text: "old", capsule: nil, options: options))
        await fulfillment(of: [firstStarted], timeout: 5)
        options.width = 420
        preview.schedule(ImagePreviewInput(text: "new fixture", capsule: nil, options: options))
        options.width = 900 // Published image must use the captured value, not mutable UI state.
        firstGate.signal()
        await fulfillment(of: [secondStarted], timeout: 5)
        let drained = expectation(description: "old publication delivered")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 5)
        XCTAssertNil(preview.rendered, "An obsolete render must not replace the pending preview")
        let published = expectation(description: "latest preview published")
        let subscription = preview.$rendered.compactMap { $0 }.sink { _ in published.fulfill() }
        secondGate.signal()
        await fulfillment(of: [published], timeout: 5)
        withExtendedLifetime(subscription) {}
        let result = try XCTUnwrap(preview.rendered)
        XCTAssertEqual(result.bitmap.pixelsWide, 420)
        let png = try result.data(format: "png")
        XCTAssertEqual(NSBitmapImageRep(data: png)?.pixelsWide, 420)
        XCTAssertNil(preview.error)
    }

    @MainActor func testCancelRejectsAlreadyRunningRenderFailure() async {
        let started = expectation(description: "renderer entered")
        let finished = expectation(description: "renderer exited")
        let gate = DispatchSemaphore(value: 0)
        let preview = ImagePreviewController(render: { _ in
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            defer { finished.fulfill() }
            throw CapsuleError.message("cancelled render failure")
        })
        preview.schedule(ImagePreviewInput(text: "fixture", capsule: nil, options: ImageOptions()))
        await fulfillment(of: [started], timeout: 5)
        preview.cancel()
        gate.signal()
        await fulfillment(of: [finished], timeout: 5)
        let drained = expectation(description: "cancelled publication drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 5)
        XCTAssertNil(preview.rendered)
        XCTAssertNil(preview.error)
    }


    @MainActor func testRealAutosaveAndFinalFlushReportDiskFailureWithoutReplacingFile() async throws {
        let storage = temporaryStorage()
        let directory = storage.fileURL.deletingLastPathComponent()
        let original = Data("fixture blocks directory creation".utf8)
        try original.write(to: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(storage: storage)
        let failed = expectation(description: "autosave failure delivered on main")
        let subscription = store.$error.compactMap { $0 }.sink { message in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(message.hasPrefix("本地保存失败："))
            failed.fulfill()
        }
        store.state.imageOptions.watermark = "fixture"
        await fulfillment(of: [failed], timeout: 5)
        subscription.cancel()
        store.error = nil
        store.saveNow()
        XCTAssertTrue(store.error?.hasPrefix("本地保存失败：") == true)
        XCTAssertEqual(try Data(contentsOf: directory), original)
    }

    @MainActor func testSupersededQueuedPreviewIsSkippedBeforeRendering() async {
        let published = expectation(description: "new request failure published")
        let preview = ImagePreviewController(render: { input in
            XCTAssertEqual(input.text, "latest", "Cancelled queued requests must not render")
            throw CapsuleError.message("latest failure")
        })
        let subscription = preview.$error.compactMap { $0 }.sink { message in
            XCTAssertEqual(message, "latest failure")
            published.fulfill()
        }
        preview.schedule(ImagePreviewInput(text: "obsolete", capsule: nil, options: ImageOptions()))
        preview.schedule(ImagePreviewInput(text: "latest", capsule: nil, options: ImageOptions()))
        await fulfillment(of: [published], timeout: 5)
        withExtendedLifetime(subscription) {}
    }


    @MainActor func testBackgroundPreviewRendersCapturedRTFCapsuleAndBackground() async throws {
        let source = NSAttributedString(string: "Styled fixture", attributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.blue])
        let capsule = try RichText.capture(RichText.snapshot(source), name: "fixture capsule")
        var options = ImageOptions(); options.width = 420; options.scale = 1
        // An actual renderer output provides a valid bitmap background fixture.
        var backgroundOptions = ImageOptions(); backgroundOptions.width = 320; backgroundOptions.scale = 1; backgroundOptions.useCapsule = false
        options.backgroundImage = try ImageRenderer.render(text: "Background fixture", capsule: nil, options: backgroundOptions).data(format: "png")
        let preview = ImagePreviewController()
        let completed = expectation(description: "real styled preview published")
        let subscription = preview.$rendered.compactMap { $0 }.sink { _ in completed.fulfill() }
        let failure = preview.$error.compactMap { $0 }.sink { message in XCTFail(message); completed.fulfill() }
        preview.schedule(ImagePreviewInput(text: "Styled text\nSecond line 🙂", capsule: capsule, options: options))
        await fulfillment(of: [completed], timeout: 5)
        withExtendedLifetime((subscription, failure)) {}
        let result = try XCTUnwrap(preview.rendered)
        XCTAssertEqual(result.bitmap.pixelsWide, 420)
        XCTAssertGreaterThan(result.bitmap.pixelsHigh, 60)
        XCTAssertNotNil(NSBitmapImageRep(data: try result.data(format: "png")))
    }

}
