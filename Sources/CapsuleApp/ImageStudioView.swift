import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CapsuleCore

struct ImageStudioView: View {
    @ObservedObject var store: AppStore
    @State private var rendered: RenderedTextImage?
    @State private var renderError: String?
    @State private var renderTask: Task<Void, Never>?
    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        smallTitle("文字内容", symbol: "text.alignleft")
                        TextEditor(text: $store.imageText).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8).frame(height: 150)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.1)))
                        HStack { Text("\(store.imageText.count) 字").font(.system(size: 10)).foregroundStyle(.secondary); Spacer(); Button("读取剪贴板") { loadClipboard() }.buttonStyle(.borderless).font(.system(size: 11)) }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        smallTitle("文字格式", symbol: "textformat")
                        Toggle("使用当前格式胶囊", isOn: $store.state.imageOptions.useCapsule).font(.system(size: 12)).disabled(store.activeCapsule == nil)
                        if store.state.imageOptions.useCapsule, let capsule = store.activeCapsule {
                            Label(capsule.name, systemImage: "capsule.lefthalf.filled").font(.system(size: 11)).foregroundStyle(capsuleAccent)
                        } else {
                            Picker("字体", selection: $store.state.imageOptions.fontName) {
                                Text("系统字体").tag("")
                                ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { Text($0).tag($0) }
                            }.font(.system(size: 11))
                            valueSlider("字号", value: $store.state.imageOptions.fontSize, range: 8...80, unit: "pt")
                            valueSlider("行距", value: $store.state.imageOptions.lineSpacing, range: 0...40, unit: "pt")
                            colorPicker("文字颜色", binding: $store.state.imageOptions.foreground)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        smallTitle("画布与外观", symbol: "square.dashed")
                        Picker("预设", selection: Binding(get: { "custom" }, set: setPreset)) {
                            Text("自定义").tag("custom"); Text("浅色纸张").tag("light"); Text("深色卡片").tag("dark")
                        }.font(.system(size: 11))
                        valueSlider("宽度", value: $store.state.imageOptions.width, range: 320...2400, unit: "pt")
                        Picker("清晰度", selection: $store.state.imageOptions.scale) { Text("1×").tag(1.0); Text("2×").tag(2.0); Text("3×").tag(3.0) }.pickerStyle(.segmented)
                        colorPicker("背景颜色", binding: $store.state.imageOptions.card.background)
                        HStack {
                            Button(store.state.imageOptions.backgroundImage == nil ? "选择本地背景图" : "更换背景图") { chooseBackground() }
                            if store.state.imageOptions.backgroundImage != nil { Button("移除") { store.state.imageOptions.backgroundImage = nil }.buttonStyle(.borderless) }
                        }.controlSize(.small)
                        valueSlider("内边距", value: $store.state.imageOptions.card.padding, range: 0...160, unit: "pt")
                        valueSlider("圆角", value: $store.state.imageOptions.card.cornerRadius, range: 0...100, unit: "pt")
                        valueSlider("阴影", value: $store.state.imageOptions.card.shadow, range: 0...40, unit: "pt")
                        valueSlider("边框", value: $store.state.imageOptions.card.borderWidth, range: 0...12, unit: "pt")
                        if store.state.imageOptions.card.borderWidth > 0 { colorPicker("边框颜色", binding: $store.state.imageOptions.card.borderColor) }
                        TextField("水印（可选）", text: $store.state.imageOptions.watermark).textFieldStyle(.roundedBorder).font(.system(size: 11))
                    }
                }.padding(22)
            }.frame(minWidth: 275, idealWidth: 310, maxWidth: 360)
            VStack(spacing: 0) {
                HStack {
                    Text("图片预览").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if let rendered { Text("\(rendered.bitmap.pixelsWide) × \(rendered.bitmap.pixelsHigh)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary) }
                }.padding(18)
                ScrollView([.vertical, .horizontal]) {
                    if let rendered {
                        Image(nsImage: rendered.image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .frame(width: 390, height: max(1, 390 * rendered.pointSize.height / rendered.pointSize.width))
                            .padding(22).onDrag { dragProvider(rendered) }
                    } else {
                        VStack(spacing: 15) {
                            Image(systemName: "photo").font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
                            Text(renderError ?? "输入文字，预览将在这里出现").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 300)
                        }.padding(40)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.035))
                if let renderError { Text(renderError).font(.system(size: 10)).foregroundStyle(.orange).padding(12) }
                HStack(spacing: 10) {
                    Label("拖动图片即可分享", systemImage: "hand.draw").font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button { copyImage() } label: { Image(systemName: "doc.on.doc"); Text("复制图片") }.buttonStyle(.bordered)
                    Button("保存…") { saveImage() }.buttonStyle(.borderedProminent)
                }.controlSize(.small).padding(16).disabled(rendered == nil || renderError != nil)
            }.frame(minWidth: 420, maxWidth: .infinity)
        }
        .onAppear { scheduleRender() }
        .onDisappear { renderTask?.cancel() }
        .onChange(of: store.imageText) { _, _ in scheduleRender() }
        .onChange(of: store.state.imageOptions) { _, _ in scheduleRender() }
        .onChange(of: store.state.activeCapsuleID) { _, _ in
            if let capsule = store.activeCapsule, store.state.imageOptions.useCapsule { store.state.imageOptions.card = capsule.card }
            scheduleRender()
        }
        .onChange(of: store.state.imageOptions.useCapsule) { _, use in
            if use, let capsule = store.activeCapsule { store.state.imageOptions.card = capsule.card }
        }
    }
    func smallTitle(_ title: String, symbol: String) -> some View { Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold)) }
    func valueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(spacing: 5) {
            HStack { Text(title); Spacer(); Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit().foregroundStyle(.secondary) }.font(.system(size: 10))
            Slider(value: value, in: range, step: 1).controlSize(.small)
        }
    }
    func colorPicker(_ title: String, binding: Binding<RGBA>) -> some View {
        ColorPicker(title, selection: Binding(get: { Color(nsColor: binding.wrappedValue.nsColor) }, set: { binding.wrappedValue = RGBA(NSColor($0)) }), supportsOpacity: false).font(.system(size: 11))
    }
    func scheduleRender() {
        renderTask?.cancel(); rendered = nil
        renderTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 180_000_000); try Task.checkCancellation()
                rendered = try ImageRenderer.render(text: store.imageText, capsule: store.activeCapsule, options: store.state.imageOptions)
                renderError = nil
            } catch is CancellationError {} catch { rendered = nil; renderError = error.localizedDescription }
        }
    }
    func loadClipboard() {
        do {
            if let text = try store.clipboard.currentOriginal().text { store.imageText = text } else { store.report("剪贴板没有文本") }
        } catch { store.fail(error) }
    }
    func chooseBackground() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                guard data.count <= 20 * 1024 * 1024, NSImage(data: data) != nil else { throw CapsuleError.message("请选择不超过 20 MB 的有效图片。") }
                store.state.imageOptions.backgroundImage = data
            } catch { store.fail(error) }
        }
    }
    func setPreset(_ value: String) {
        guard value != "custom" else { return }
        store.state.imageOptions.backgroundImage = nil
        store.state.imageOptions.card.background = value == "dark" ? RGBA(0.10, 0.13, 0.20) : RGBA(0.97, 0.96, 0.93)
        store.state.imageOptions.foreground = value == "dark" ? RGBA(0.94, 0.95, 0.98) : RGBA(0.12, 0.15, 0.21)
        store.state.imageOptions.useCapsule = false
    }
    func copyImage() {
        guard let rendered else { return }
        do { store.clipboard.copyImage(try rendered.data(format: "png")) } catch { store.fail(error) }
    }
    func saveImage() {
        guard let rendered else { return }
        let panel = NSSavePanel(); let format = store.state.settings.imageFormat
        panel.allowedContentTypes = [format == "jpg" ? .jpeg : .png]; panel.nameFieldStringValue = "格式胶囊-\(Date().formatted(.dateTime.year().month().day()).replacingOccurrences(of: "/", with: "-" )).\(format)"
        if panel.runModal() == .OK, let url = panel.url {
            do { try rendered.data(format: format).write(to: url, options: .atomic); store.report("图片已保存：\(url.lastPathComponent)") } catch { store.fail(error) }
        }
    }
    func dragProvider(_ rendered: RenderedTextImage) -> NSItemProvider {
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FormatCapsule-Drag", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("文字卡片-\(UUID().uuidString).png")
            try rendered.data(format: "png").write(to: url)
            return NSItemProvider(contentsOf: url) ?? NSItemProvider()
        } catch { store.fail(error); return NSItemProvider() }
    }
}
