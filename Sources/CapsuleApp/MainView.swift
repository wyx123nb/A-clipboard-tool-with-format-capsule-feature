import SwiftUI
import AppKit
import CapsuleCore

let capsuleAccent = Color(red: 0.28, green: 0.34, blue: 0.88)

struct MainView: View {
    @ObservedObject var store: AppStore
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 214)
            Divider()
            VStack(spacing: 0) {
                header
                Divider().opacity(0.6)
                Group {
                    switch store.page {
                    case .capsules: CapsulesView(store: store)
                    case .history: HistoryView(store: store)
                    case .image: ImageStudioView(store: store)
                    case .settings: SettingsView(store: store)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                statusBar
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(capsuleAccent)
        .preferredColorScheme(store.state.settings.appearance == "light" ? .light : store.state.settings.appearance == "dark" ? .dark : nil)
        .alert("格式胶囊", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("知道了") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(spacing: 11) {
                Image(systemName: "capsule.lefthalf.filled").font(.system(size: 25, weight: .medium)).rotationEffect(.degrees(-28)).foregroundStyle(.white)
                    .frame(width: 45, height: 45).background(LinearGradient(colors: [capsuleAccent, .purple.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) { Text("格式胶囊").font(.system(size: 19, weight: .bold)); Text("FORMAT CAPSULE").font(.system(size: 9, weight: .semibold, design: .rounded)).tracking(1.5).foregroundStyle(.secondary) }
            }.padding(.top, 34)
            VStack(spacing: 7) {
                ForEach(AppPage.allCases) { page in
                    Button { store.page = page } label: {
                        HStack(spacing: 12) {
                            Image(systemName: page.symbol).font(.system(size: 16)).frame(width: 23)
                            Text(page.rawValue).font(.system(size: 13, weight: store.page == page ? .semibold : .medium))
                            Spacer()
                            if page == .capsules { Text("\(store.state.capsules.count)").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 3).background(.primary.opacity(0.06), in: Capsule()) }
                        }.padding(.horizontal, 13).padding(.vertical, 12)
                        .background(store.page == page ? capsuleAccent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(store.page == page ? capsuleAccent : .primary.opacity(0.72))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack { Circle().fill(store.state.settings.automaticFormatting ? Color.green : Color.orange).frame(width: 6, height: 6); Text(store.state.settings.automaticFormatting ? "自动套用已开启" : "自动套用已暂停").font(.system(size: 11, weight: .medium)) }
                Text(store.activeCapsule?.name ?? "激活胶囊后开始使用").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                Toggle("自动套用", isOn: Binding(get: { store.state.settings.automaticFormatting }, set: store.setAutomatic)).toggleStyle(.switch).controlSize(.small).font(.system(size: 11))
            }.padding(14).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            Label("只在本机 · 安心复制", systemImage: "lock.shield").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.bottom, 18)
        }.padding(.horizontal, 17).background(.primary.opacity(0.018))
    }
    var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                Text(store.page.rawValue).font(.system(size: 27, weight: .bold))
                Text(store.page.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if store.page == .capsules {
                Button { store.clipboard.captureSelection() } label: { Label("刷取选区格式", systemImage: "paintbrush.pointed.fill").padding(.horizontal, 5).padding(.vertical, 3) }.buttonStyle(.borderedProminent)
            }
            if store.page == .image { Button { store.clipboard.selectionToImage() } label: { Label("读取选区", systemImage: "text.cursor") }.buttonStyle(.bordered) }
        }.padding(.horizontal, 30).padding(.top, 35).padding(.bottom, 24)
    }
    var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").foregroundStyle(capsuleAccent)
            Text(store.status).lineLimit(1)
            Spacer(minLength: 10)
            if !store.accessibilityAllowed { Button("授权辅助功能") { store.show(.settings) }.buttonStyle(.plain).foregroundStyle(capsuleAccent) }
        }.font(.system(size: 10)).padding(.horizontal, 22).frame(height: 34).background(.primary.opacity(0.025))
    }
}

struct Surface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.padding(20).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.06))) }
}

struct RichTextPreview: NSViewRepresentable {
    let attributed: NSAttributedString
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true; view.drawsBackground = false
        view.textContainerInset = NSSize(width: 3, height: 7); view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]; view.textContainer?.widthTracksTextView = true
        scroll.documentView = view; return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let text = view.documentView as? NSTextView else { return }
        text.textStorage?.setAttributedString(attributed)
        text.setFrameSize(NSSize(width: view.contentSize.width, height: max(view.contentSize.height, text.intrinsicContentSize.height)))
    }
}

struct EmptyPanel: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 15) {
            Image(systemName: symbol).font(.system(size: 43, weight: .light)).foregroundStyle(capsuleAccent).frame(width: 100, height: 100).background(capsuleAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 28))
            Text(title).font(.system(size: 21, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(6).frame(maxWidth: 430)
        }.padding(36).frame(maxWidth: .infinity)
    }
}
