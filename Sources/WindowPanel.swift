import SwiftUI

@MainActor
final class WindowPanel {
    private let panel: NSPanel

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
    }

    func hide() {
        guard panel.isVisible || panel.contentView is NSHostingView<WindowList> else { return }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func show(app: NSRunningApplication, windows: [WindowChoice], selected: Int, onPick: @escaping (Int) -> Void) {
        guard !windows.isEmpty else { hide(); return }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(356, bounds.width)
        let height = min(56 + CGFloat(min(windows.count, 9)) * 36, bounds.height)
        let frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
        let strings = Strings(.current)
        let content = WindowList(name: app.localizedName ?? strings["windows"], windows: windows,
                                 selected: selected, strings: strings, onPick: onPick)
        if let host = panel.contentView as? NSHostingView<WindowList> {
            host.rootView = content
        } else {
            let host = NSHostingView(rootView: content)
            host.sizingOptions = []
            panel.contentView = host
        }
        panel.setFrame(frame.integral, display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

private struct WindowList: View {
    let name: String
    let windows: [WindowChoice]
    let selected: Int
    let strings: Strings
    let onPick: (Int) -> Void
    private var hovered = State<Int?>(initialValue: nil)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(name).font(.headline).lineLimit(1)
                Spacer()
                Text(strings.windowCount(windows.count)).foregroundStyle(.secondary).font(.caption)
            }
            .frame(height: 38).padding(.horizontal, 10)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(windows.indices, id: \.self) { index in
                            row(windows[index], index).id(index)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selected, initial: true) {
                    scroll.scrollTo(selected)
                }
            }
        }
        .padding(9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.12)))
        .buttonStyle(.plain)
    }

    private func row(_ choice: WindowChoice, _ index: Int) -> some View {
        let title: String
        let icon: String
        switch choice {
        case .window(let window, _):
            title = window.title.isEmpty ? strings["untitled"] : window.title
            icon = window.minimized ? "diamond.fill" : "macwindow"
        case .space(let target, let here):
            title = target.title.isEmpty ? "\(strings["untitled"]) \(index + 1)" : target.title
            icon = here ? "macwindow" : "rectangle.on.rectangle"
        }
        return Button {
            onPick(index)
        } label: {
            HStack {
                Image(systemName: icon)
                    .font(.caption).foregroundStyle(.secondary).frame(width: 16)
                Text(title)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if case .space(_, false) = choice {
                    Text(strings["otherSpace"]).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(height: 36).contentShape(Rectangle())
        }
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(selected == index ? Color.accentColor.opacity(0.28) :
                        Color.primary.opacity(hovered.wrappedValue == index ? 0.09 : 0))
        }
        .onHover { inside in hovered.wrappedValue = inside ? index : nil }
    }
}
