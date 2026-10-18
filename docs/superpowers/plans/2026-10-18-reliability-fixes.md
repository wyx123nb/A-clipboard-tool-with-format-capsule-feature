# Reliability fixes implementation plan

> Use test-driven development: reproduce each defect, apply the smallest correction, then run the full suite and an independent review.

**Goal:** Fix the clipboard transaction, CRLF styling, HTML decoding, and responsiveness defects identified in the project analysis.

**Architecture:** Preserve the SwiftUI/AppKit application and existing Core/App separation. Introduce injectable system boundaries for deterministic selection tests, cache source paragraph analysis, and move expensive persistence/rendering work to serial workers with safe publication.

**Tech Stack:** Swift 6 toolchain in Swift 5 language mode; macOS 14+; no third-party dependencies.

**Spec:** User request: “修复上面发现的问题，并补充对应的回归测试。” The preceding analysis is the scope; no new product features.

## Constraints

- Preserve original text, mixed styles, clipboard privacy filtering, capacity limits and local data compatibility.
- Tests must use unique pasteboards and temporary storage, never the user's clipboard or library.
- The initial workspace was a source-only copy; changes were reviewed against a saved pre-fix snapshot. Publication preserves the existing GitHub `main` history.
- Use independent scratch build directories to avoid the stale relocated PCH cache.

## Tasks

- [x] Rich text: add failing CRLF style assertions (including blank lines and emoji); treat CRLF as one separator. Decode HTML before sanitizing and always import sanitized UTF-8 with an explicit encoding; reject/fall back safely for undecodable HTML. Test UTF-8 and UTF-16 BOM variants through the real import path. Cache source paragraph offsets/attributes within each apply call; retain proportional grapheme mapping and test the long-template/many-short-paragraph case with a broad performance budget.
  Files: `Sources/CapsuleCore/RichText.swift`, dedicated tests under `Tests/CapsuleCoreTests/`.
- [x] Clipboard transactions: inject only OS boundaries so tests can run the actual selection workflow. Abort before copying when the current clipboard is private or a stable backup cannot be read. Check versions before and after reads; cancel when target focus changes or an independent copy occurs; never restore an ambiguous or newer clipboard. Cover normal restoration, private backups, delayed copy, target switching and newer user copies.
  Files: `Sources/CapsuleApp/ClipboardService.swift`, `SystemIntegration.swift` if needed, dedicated tests under `Tests/CapsuleAppTests/`.
- [x] Responsiveness: serialize autosave encoding/I/O off the main thread and ensure final flush saves the latest state. Render image previews off the main actor with immutable inputs, stale-result rejection and cancellation. Test latest-state persistence, clear/flush ordering, stale preview results and error handling.
  Files: `Sources/CapsuleApp/AppStore.swift`, `ImageStudioView.swift`, small worker types if needed, dedicated tests under `Tests/CapsuleAppTests/`.
- [x] Integration: run all XCTest tests and release compilation, inspect new image outputs, review the complete diff, address actionable review findings, and update verification documentation.

## Review focus

Focus loss and return during selection; private clipboard sentinels; changes during lazy clipboard reads; HTML encoding declarations conflicting with canonical UTF-8; rapid rendering/save requests finishing out of order. Tests must assert user-visible outcomes, not source-code structure.


## Completion evidence

- `swift test`: 56 tests passed, 0 failures (2026-10-18); 31 new regression tests.
- `swift build -c release --product FormatCapsule --scratch-path /tmp/formatcapsule-release-fix-build`: succeeded.
- Stale relocated build cache cleared with `swift package clean`; the default test command now works.
- Long-template regression (20,000 source characters / 3,000 short paragraphs): about 0.028 seconds in the final debug run, below the broad 3-second guard.
- Independent review found an activation-wait interruption gap; a failing regression reproduced it, tracking was moved before task creation, and scoped re-review approved the fix.
- Generated PNG inspected; text, emoji, and final line remain visible. Actual background RTF/background-image rendering and PNG decoding are also tested.
- All clipboard tests use unique pasteboards, and persistence tests use temporary directories.

## Remaining verification boundaries

Real WPS/Word/WeChat permissions and inter-app end-to-end workflows were not exercised. Clipboard versions plus observed keyboard/focus events cannot prove the provenance of every external write (for example context-menu copying without an observed key event). Invalid/unsupported HTML encodings fall back to an available plain representation. An already-running TextKit render is allowed to finish but cannot publish stale output; final save/clear still waits for durable disk completion.

The supplied GitHub repository had only README.md at inspected commit `3e654c53128fe2acfbd150df34d4639d1d769d45`. The user subsequently requested committing and pushing the repaired project and its regression tests; this initial commit is retained as the publication base.
