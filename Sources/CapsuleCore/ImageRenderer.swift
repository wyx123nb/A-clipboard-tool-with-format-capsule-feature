import AppKit

public struct RenderedTextImage {
    public let bitmap: NSBitmapImageRep
    public let pointSize: NSSize
    public var image: NSImage { let image = NSImage(size: pointSize); image.addRepresentation(bitmap); return image }
    public func data(format: String) throws -> Data {
        guard let data = bitmap.representation(using: format == "jpg" ? .jpeg : .png, properties: [.compressionFactor: 0.94]) else { throw CapsuleError.message("图片编码失败。") }
        return data
    }
}

public enum ImageRenderer {
    public static func render(text: String, capsule: FormatCapsule?, options: ImageOptions) throws -> RenderedTextImage {
        guard !text.isEmpty else { throw CapsuleError.message("请先输入文本或读取选区。") }
        guard text.utf16.count <= CapsuleLimits.maxTextLength else { throw CapsuleError.message("文本过长，请分段导出。原内容未被截断。") }
        guard (320...2400).contains(options.width), (1...3).contains(options.scale), (8...160).contains(options.fontSize), (0...160).contains(options.card.padding) else { throw CapsuleError.message("图片宽度、清晰度或字号超出可用范围。") }
        let attributed: NSAttributedString
        if options.useCapsule, let capsule { attributed = try RichText.apply(capsule, to: text) }
        else {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = options.lineSpacing
            attributed = NSAttributedString(string: text, attributes: [
                .font: NSFont(name: options.fontName, size: options.fontSize) ?? .systemFont(ofSize: options.fontSize),
                .foregroundColor: options.foreground.nsColor, .paragraphStyle: paragraph
            ])
        }
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        let shadowMargin = options.card.shadow > 0 ? ceil(options.card.shadow * 2) + 4 : 0
        let cardWidth = options.width - shadowMargin * 2
        let availableWidth = cardWidth - options.card.padding * 2
        guard availableWidth >= 40 else { throw CapsuleError.message("内边距过大，请增加宽度或减小内边距。") }
        let container = NSTextContainer(containerSize: NSSize(width: availableWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container); storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let watermarkHeight: Double = options.watermark.isEmpty ? 0 : 32
        let cardHeight = ceil(used.maxY) + options.card.padding * 2 + watermarkHeight + 4
        let size = NSSize(width: options.width, height: cardHeight + shadowMargin * 2)
        let pixelWidth = Int(ceil(size.width * options.scale)), pixelHeight = Int(ceil(size.height * options.scale))
        guard pixelHeight <= 32768, Int64(pixelWidth) * Int64(pixelHeight) <= 64_000_000 else {
            throw CapsuleError.message("完整图片超出安全尺寸。请降低清晰度、增加宽度或分段导出；文本未被截断。")
        }
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelHeight, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CapsuleError.message("无法分配图片内存。") }
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.cgContext.scaleBy(x: options.scale, y: options.scale)
        context.cgContext.translateBy(x: 0, y: size.height); context.cgContext.scaleBy(x: 1, y: -1)
        // TextKit needs to know the coordinates are flipped, otherwise every glyph is upside down.
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        let cardRect = NSRect(x: shadowMargin, y: shadowMargin, width: cardWidth, height: cardHeight)
        let path = NSBezierPath(roundedRect: cardRect, xRadius: options.card.cornerRadius, yRadius: options.card.cornerRadius)
        context.cgContext.saveGState()
        if options.card.shadow > 0 { context.cgContext.setShadow(offset: CGSize(width: 0, height: 3), blur: options.card.shadow, color: NSColor.black.withAlphaComponent(0.18).cgColor) }
        options.card.background.nsColor.setFill(); path.fill(); context.cgContext.restoreGState()
        context.cgContext.saveGState(); path.addClip()
        if let data = options.backgroundImage, let background = NSImage(data: data), background.size.width > 0, background.size.height > 0 {
            background.draw(in: cardRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        context.cgContext.restoreGState()
        if options.card.borderWidth > 0 {
            context.cgContext.saveGState(); path.addClip()
            options.card.borderColor.nsColor.setStroke(); path.lineWidth = options.card.borderWidth * 2; path.stroke()
            context.cgContext.restoreGState()
        }
        let origin = NSPoint(x: shadowMargin + options.card.padding, y: shadowMargin + options.card.padding)
        let glyphRange = layout.glyphRange(for: container)
        layout.drawBackground(forGlyphRange: glyphRange, at: origin)
        layout.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        if !options.watermark.isEmpty {
            let watermark = NSAttributedString(string: options.watermark, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: options.foreground.nsColor.withAlphaComponent(0.55)])
            watermark.draw(in: NSRect(x: origin.x, y: cardRect.maxY - options.card.padding - 16, width: availableWidth, height: 20))
        }
        context.flushGraphics()
        return RenderedTextImage(bitmap: bitmap, pointSize: size)
    }
}
