import AppKit
import CapsuleCore
import SwiftUI

/// Value-only inputs: the renderer never reads a live store or view binding.
struct ImagePreviewInput {
    let text: String
    let capsule: FormatCapsule?
    let options: ImageOptions
}

@MainActor final class ImagePreviewController: ObservableObject {
    @Published private(set) var rendered: RenderedTextImage?
    @Published private(set) var error: String?
    private let queue = DispatchQueue(label: "FormatCapsule.image-preview", qos: .userInitiated)
    private var work: DispatchWorkItem?
    private var revision: UInt64 = 0
    private let render: (ImagePreviewInput) throws -> RenderedTextImage

    init(render: @escaping (ImagePreviewInput) throws -> RenderedTextImage = {
        try ImageRenderer.render(text: $0.text, capsule: $0.capsule, options: $0.options)
    }) { self.render = render }

    func schedule(_ input: ImagePreviewInput) {
        cancel(); rendered = nil; error = nil
        let expectedRevision = revision
        let render = self.render
        let pending = DispatchWorkItem { [weak self] in
            // Every render uses its own TextKit objects and graphics context on
            // this serial queue. Only its completed bitmap crosses to the UI.
            let result = autoreleasepool { Result { try render(input) } }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == expectedRevision else { return }
                switch result {
                case .success(let image): self.rendered = image; self.error = nil
                case .failure(let error): self.rendered = nil; self.error = error.localizedDescription
                }
            }
        }
        work = pending
        queue.asyncAfter(deadline: .now() + 0.18, execute: pending)
    }

    func cancel() {
        revision &+= 1
        work?.cancel(); work = nil
    }
}
