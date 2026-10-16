import SwiftUI
import AppKit
import CapsuleCore

struct CapsulesView: View {
    @ObservedObject var store: AppStore
    @State private var replacement: UUID?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let capsule = store.activeCapsule {
                    HStack(spacing: 18) {
                        Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(.white.opacity(0.9)).frame(width: 54, height: 54).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                        VStack(alignment: .leading, spacing: 7) {
                            Text("当前格式 · \(capsule.name)").font(.system(size: 17, weight: .semibold))
                            Text(store.state.settings.automaticFormatting ? "接下来复制的文本，粘贴时自动穿上这套格式。" : "自动套用已暂停，仍可使用胶囊粘贴快捷键。").font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        Text(store.state.settings.shortcuts[ShortcutAction.cycle.rawValue]?.display ?? "⌃⌥⌘C").font(.system(size: 11, design: .monospaced)).padding(9).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
                    }.padding(23).foregroundStyle(.white).background(LinearGradient(colors: [capsuleAccent, Color(red: 0.40, green: 0.32, blue: 0.74)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 18))
                } else {
                    VStack(spacing: 12) {
                        EmptyPanel(symbol: "paintbrush.pointed", title: "你的第一枚格式胶囊", detail: "在网页或文档中选中一段有格式的文字，\n刷取后，就能让新内容延续它的风格。")
                        Button("从选区刷取格式") { store.clipboard.captureSelection() }.buttonStyle(.borderedProminent).controlSize(.large)
                        Text("也可以手动复制后，从历史记录中提取格式").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }.padding(.vertical, 10)
                }
                HStack { Text("我的胶囊").font(.system(size: 15, weight: .semibold)); Text("\(store.state.capsules.count) / \(store.state.settings.capsuleLimit)").font(.system(size: 11)).foregroundStyle(.secondary); Spacer(); Text("拖动排序 · 满额时替换创建最早的一枚").font(.system(size: 10)).foregroundStyle(.tertiary) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                    ForEach(store.state.capsules) { capsule in
                        capsuleCard(capsule)
                            .draggable(capsule.id.uuidString)
                            .dropDestination(for: String.self) { values, _ in
                                guard let value = values.first, let id = UUID(uuidString: value), store.state.capsules.contains(where: { $0.id == id }) else { return false }
                                store.moveCapsule(id, before: capsule.id); return true
                            }
                    }
                    if !store.state.capsules.isEmpty && store.state.capsules.count < store.state.settings.capsuleLimit {
                        Button { store.clipboard.captureSelection() } label: {
                            VStack(spacing: 13) { Image(systemName: "plus").font(.system(size: 25, weight: .light)); Text("刷取新的格式").font(.system(size: 12)) }
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 240)
                                .background(RoundedRectangle(cornerRadius: 16).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 5])).foregroundStyle(.primary.opacity(0.13)))
                        }.buttonStyle(.plain)
                    }
                }
                Surface {
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "lightbulb").foregroundStyle(.orange).font(.system(size: 19))
                        VStack(alignment: .leading, spacing: 7) {
                            Text("标题归标题，正文归正文").font(.system(size: 12, weight: .semibold))
                            Text("完整保存混合格式，按段落顺序套用。多出的段落沿用末段样式；段内按相对位置映射。圆角与阴影可在转图片时完整呈现。").font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(4)
                        }
                    }
                }
            }.padding(28)
        }
        .sheet(item: Binding(get: { replacement.map(Replacement.init) }, set: { replacement = $0?.id })) { value in
            replacementSheet(value.id)
        }
    }
    struct Replacement: Identifiable { let id: UUID }
    func capsuleCard(_ capsule: FormatCapsule) -> some View {
        let active = capsule.id == store.state.activeCapsuleID
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "capsule.lefthalf.filled").foregroundStyle(capsuleAccent)
                Text(capsule.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer()
                if active { Text("使用中").font(.system(size: 9, weight: .semibold)).foregroundStyle(capsuleAccent).padding(.horizontal, 7).padding(.vertical, 4).background(capsuleAccent.opacity(0.10), in: Capsule()) }
                Menu {
                    Button("重命名") { store.rename(capsule) }
                    Button("从选区替换格式") { store.clipboard.captureSelection(replacing: capsule.id) }
                    Button("从历史记录替换格式") { replacement = capsule.id }
                    Divider()
                    Button("删除胶囊", role: .destructive) { store.removeCapsule(capsule.id) }
                } label: { Image(systemName: "ellipsis").frame(width: 16, height: 18) }.menuStyle(.borderlessButton).frame(width: 23)
            }
            RichTextPreview(attributed: capsule.attributedText).frame(height: 112).padding(8)
                .background(Color(nsColor: capsule.card.background.nsColor), in: RoundedRectangle(cornerRadius: 9))
                .environment(\.colorScheme, .light)
            Text(RichText.fontSummary(capsule)).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            if !capsule.fontWarnings.isEmpty {
                Label("缺少字体，已替代：" + capsule.fontWarnings.joined(separator: "、"), systemImage: "exclamationmark.triangle").font(.system(size: 9)).foregroundStyle(.orange)
            }
            HStack {
                Text(capsule.createdAt, format: .dateTime.month().day()).font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button(active ? "已激活" : "使用此格式") { store.select(capsule) }.buttonStyle(.bordered).controlSize(.small).disabled(active)
            }
        }.padding(17).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(active ? capsuleAccent.opacity(0.5) : .primary.opacity(0.07), lineWidth: active ? 1.5 : 1))
    }
    func replacementSheet(_ id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("从历史替换格式").font(.title2.bold())
            let entries = store.state.history.filter { $0.snapshot.hasRichText }
            if entries.isEmpty { Text("没有富文本历史。请先在其他应用复制带格式的文字。").foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                Button { store.capture(entry.snapshot, replacing: id); replacement = nil } label: { Text(String((entry.snapshot.text ?? "富文本").prefix(100))).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(.bordered)
            }
            HStack { Spacer(); Button("取消") { replacement = nil } }
        }.padding(28).frame(width: 470)
    }
}

struct HistoryView: View {
    @ObservedObject var store: AppStore
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("最近 \(store.state.history.count) 条").font(.system(size: 13, weight: .semibold))
                    Text("固定项计入 \(store.state.settings.historyLimit) 条上限").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("清空历史", role: .destructive) { store.confirm("清空所有历史？", detail: "包含已固定的记录。已保存的格式胶囊会保留。") { store.state.history.removeAll() } }.buttonStyle(.borderless).disabled(store.state.history.isEmpty)
                }
                if store.state.history.isEmpty { EmptyPanel(symbol: "doc.on.clipboard", title: "给复制留一点记忆", detail: "现在去复制一段文字或一张图片，\n最近的内容会自动出现在这里。") }
                if !store.state.history.isEmpty && store.state.history.allSatisfy(\.pinned) && store.state.history.count == store.state.settings.historyLimit {
                    Label("所有记录均已固定，新的复制不会进入历史。", systemImage: "pin.fill").font(.system(size: 12)).foregroundStyle(.orange).padding(12)
                }
                ForEach(Array(store.state.history.enumerated()), id: \.element.id) { index, entry in
                    historyCard(entry, index: index)
                }
            }.padding(28)
        }
    }
    func historyCard(_ entry: ClipboardEntry, index: Int) -> some View {
        Surface {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 9) {
                    Image(systemName: entry.snapshot.kind.symbol).foregroundStyle(capsuleAccent).frame(width: 29, height: 29).background(capsuleAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    Text(entry.snapshot.kind.title).font(.system(size: 12, weight: .semibold))
                    if let source = entry.sourceApplication { Text(source).font(.system(size: 10)).foregroundStyle(.secondary) }
                    Spacer()
                    Text(entry.copiedAt, format: .dateTime.hour().minute().second()).font(.system(size: 10)).foregroundStyle(.secondary)
                    Button { if let i = store.state.history.firstIndex(where: { $0.id == entry.id }) { store.state.history[i].pinned.toggle() } } label: { Image(systemName: entry.pinned ? "pin.fill" : "pin") }.buttonStyle(.borderless).help(entry.pinned ? "取消固定" : "固定记录")
                    Button { store.state.history.removeAll { $0.id == entry.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("删除记录")
                }
                if let image = entry.snapshot.image { Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 140, alignment: .leading) }
                else { Text(String((entry.snapshot.text ?? filePreview(entry.snapshot)).prefix(450))).font(.system(size: 13)).lineLimit(5).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack(spacing: 10) {
                    Button("原样粘贴") { store.clipboard.paste(entry.snapshot, mode: .original) }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
                    Button("纯文本") { store.clipboard.paste(entry.snapshot, mode: .plain) }.buttonStyle(.bordered).disabled(entry.snapshot.text == nil || entry.snapshot.hasFiles)
                    Button("套用胶囊") { store.clipboard.paste(entry.snapshot, mode: .capsule) }.buttonStyle(.bordered).disabled(store.activeCapsule == nil || entry.snapshot.text == nil || entry.snapshot.image != nil || entry.snapshot.hasFiles)
                    Spacer()
                    Menu {
                        Button("提取格式为胶囊") { store.capture(entry.snapshot) }.disabled(!entry.snapshot.hasRichText)
                        Button("文本转图片") { store.imageText = entry.snapshot.text ?? ""; store.show(.image) }.disabled(entry.snapshot.text == nil || entry.snapshot.hasFiles)
                        Button("复制原始内容") { do { try store.clipboard.writeInternal(entry.snapshot); store.report("原始内容已复制") } catch { store.fail(error) } }
                    } label: { Label("更多", systemImage: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                }.controlSize(.small)
            }
        }
    }
    func filePreview(_ snapshot: ClipboardSnapshot) -> String {
        snapshot.items.compactMap { $0.representations[NSPasteboard.PasteboardType.fileURL.rawValue].flatMap { String(data: $0, encoding: .utf8) } }.joined(separator: "\n")
    }
}
