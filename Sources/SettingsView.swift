import SwiftUI
import ServiceManagement

private enum Pane: String, CaseIterable {
    case general, switching

    var id: NSToolbarItem.Identifier { .init(rawValue) }
    var symbol: String { self == .general ? "gearshape" : "rectangle.on.rectangle" }
}

@MainActor
final class SettingsWindow: NSWindowController, NSToolbarDelegate {
    private unowned let app: AppController
    private var pane = Pane.general

    init(app: AppController) {
        self.app = app
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsView.width, height: 162),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .canJoinAllApplications]
        window.toolbarStyle = .preference
        let toolbar = NSToolbar(identifier: "CmdTabSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        // This menu bar app has no File → Close menu item to provide ⌘W.
        let closeButton = window.standardWindowButton(.closeButton)
        closeButton?.keyEquivalent = "w"
        closeButton?.keyEquivalentModifierMask = .command
        display(.general)
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present(fromMenuAt point: NSPoint?) {
        guard let window else { return }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }

        let menuScreen = point.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        if let screen = menuScreen ?? window.screen ?? NSScreen.main,
           let origin = Self.reposition(window.frame, in: screen.visibleFrame) {
            window.setFrameOrigin(origin)
        }
        window.makeKeyAndOrderFront(nil)
        if point != nil && !NSApp.isActive {
            // An explicit menu selection should bring this accessory app ahead of the active app.
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
        } else {
            NSApp.activate()
        }
    }

    // Preserve the user's position unless the title bar is unreachable on the requested display.
    static func reposition(_ frame: NSRect, in bounds: NSRect) -> NSPoint? {
        let titleBar = NSPoint(x: frame.midX, y: frame.maxY - 12)
        guard !bounds.contains(titleBar) else { return nil }
        return NSPoint(x: bounds.midX - frame.width / 2, y: bounds.midY - frame.height / 2)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Pane.allCases.map(\.id)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = Pane(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = app.strings[pane.rawValue]
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
        item.target = self
        item.action = #selector(selectPane)
        return item
    }

    @objc private func selectPane(_ item: NSToolbarItem) {
        guard let selected = Pane(rawValue: item.itemIdentifier.rawValue), selected != pane else { return }
        display(selected)
    }

    func updateLabels() {
        window?.title = app.strings[pane.rawValue]
        for item in window?.toolbar?.items ?? [] {
            item.label = app.strings[item.itemIdentifier.rawValue]
        }
    }

    private func display(_ selected: Pane) {
        guard let window else { return }
        pane = selected
        window.toolbar?.selectedItemIdentifier = pane.id
        updateLabels()
        let view = SettingsView(app: app, pane: selected) { [weak self] height in
            guard let self, pane == selected else { return }
            resize(to: height)
        }
        let host = NSHostingView(rootView: view)
        let height = host.fittingSize.height
        host.sizingOptions = []
        window.contentView = host
        resize(to: height)
    }

    // Keep the toolbar in place when the pane or permission notice changes height.
    private func resize(to height: CGFloat) {
        guard let window, height > 0 else { return }
        let content = NSRect(x: 0, y: 0, width: SettingsView.width, height: ceil(height))
        var frame = window.frameRect(forContentRect: content)
        guard frame.size != window.frame.size else { return }
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: window.isVisible)
    }
}

private struct SettingsView: View {
    static let width: CGFloat = 372
    @ObservedObject var app: AppController
    let pane: Pane
    let resize: (CGFloat) -> Void
    @AppStorage(Option.menuBar.rawValue) private var menuBar = true
    @AppStorage(Option.focusNext.rawValue) private var focusNext = false
    private var strings: Strings { app.strings }

    var body: some View {
        Group {
            switch pane {
            case .general: general
            case .switching: switching
            }
        }
        .toggleStyle(.checkbox)
        .padding(22)
        .frame(width: Self.width)
        .frame(minHeight: 162)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resize($0) }
    }

    private var general: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Picker(strings["language"], selection: $app.language) {
                    Text(strings["system"]).tag(AppLanguage.system)
                    Text(verbatim: "简体中文").tag(AppLanguage.chinese)
                    Text(verbatim: "English").tag(AppLanguage.english)
                }
                .fixedSize()
                Toggle(strings["login"], isOn: Binding(
                    get: { app.login == .enabled || app.login == .requiresApproval },
                    set: app.changeLogin))
                if app.login == .requiresApproval {
                    Button(strings["loginItems"]) { SMAppService.openSystemSettingsLoginItems() }
                }
                if app.loginFailed {
                    Text(strings["loginError"]).font(.caption).foregroundStyle(.red)
                }
                Toggle(strings["menuBar"], isOn: $menuBar)
                    .onChange(of: menuBar) { app.setMenuBarVisible(menuBar) }
                if !menuBar {
                    Text(strings["reopenHint"]).font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 9) {
                HStack {
                    Circle()
                        .fill(app.status == .ready ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(app.statusTitle).foregroundStyle(.secondary)
                    Button(app.pauseTitle, action: app.pause)
                    Button(strings["quit"], action: app.quit).keyboardShortcut("q")
                }
                .controlSize(.small)
                if app.status != .ready && app.status != .paused {
                    Text(strings["accessHelp"])
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(strings["openAccess"], action: app.requestAccess)
                }
            }
        }
    }

    private var switching: some View {
        VStack(alignment: .leading, spacing: 9) {
            Setting(strings["restoreAll"], .restoreAll, shortcut: "⌘Tab")
            Setting(strings["openEmpty"], .openEmpty)
            Setting(strings["moveToDisplay"], .moveToDisplay)
                .help(strings["moveToDisplayHint"])
            Setting(strings["minimizePrevious"], .minimizePrevious)
            Toggle(strings["focusNext"], isOn: $focusNext)
                .onChange(of: focusNext) { app.updateFocusPreference() }
                .help(strings["focusNextHint"])
            Setting(strings["windowSwitcher"], .windowSwitcher, shortcut: "⌘`")
            Setting(strings["minimizeHotkey"], .minimizeHotkey, shortcut: "⇧⌘M")
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct Setting: View {
    let title: String
    let shortcut: String?
    @AppStorage private var enabled: Bool

    init(_ title: String, _ option: Option, shortcut: String? = nil) {
        self.title = title
        self.shortcut = shortcut
        _enabled = AppStorage(wrappedValue: option.initial, option.rawValue)
    }

    var body: some View {
        HStack(spacing: 14) {
            Toggle(title, isOn: $enabled)
            if let shortcut {
                Spacer(minLength: 0)
                Text(shortcut).foregroundStyle(.secondary)
            }
        }
    }
}
