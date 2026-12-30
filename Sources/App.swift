import SwiftUI
import ServiceManagement

#if !TESTING
@main
enum CmdTab {
    @MainActor static func main() {
        let app = NSApplication.shared
        Option.register()
        let delegate = AppController()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, ObservableObject {
    enum Status: String {
        case ready, paused, needsAccess, limited, unavailable
    }

    @Published var language = AppLanguage.current {
        didSet {
            AppLanguage.current = language
            updateLanguage()
        }
    }
    @Published private(set) var strings = Strings(.current)
    var statusTitle: String { strings[status.rawValue] }
    var pauseTitle: String { strings[status == .paused ? "resume" : "pause"] }

    @Published private(set) var status: Status = .needsAccess
    @Published private(set) var login = SMAppService.mainApp.status
    @Published private(set) var loginFailed = false
    private let monitor = InputMonitor()
    private var item: NSStatusItem?
    private var settings: SettingsWindow?
    private var watcher: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        item.isVisible = Option.menuBar.enabled
        self.item = item
        NotificationCenter.default.addObserver(
            self, selector: #selector(systemLanguageChanged), name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        refresh()
        if status != .ready && status != .paused { showSettings() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(restart), name: NSWorkspace.didWakeNotification, object: nil)
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher?.cancel()
        monitor.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func setMenuBarVisible(_ visible: Bool) {
        item?.isVisible = visible
    }

    func updateFocusPreference() {
        monitor.updateFocusPreference()
    }

    @objc private func systemLanguageChanged() {
        if language == .system { updateLanguage() }
    }

    private func updateLanguage() {
        strings = Strings(language)
        settings?.updateLabels()
        updateStatusItem()
    }

    @objc private func restart() {
        monitor.stop()
        refresh()
    }

    private func refresh() {
        let state: Status
        if Option.paused.enabled {
            if monitor.running { monitor.stop() }
            state = .paused
        } else if !AXIsProcessTrusted() {
            if monitor.running { monitor.stop() }
            state = .needsAccess
        } else {
            monitor.start()
            state = !monitor.running ? .unavailable : (Access.allowed() ? .ready : .limited)
        }
        if state != status { status = state }
        updateStatusItem()
        if login != SMAppService.mainApp.status { login = SMAppService.mainApp.status }
    }

    private func updateStatusItem() {
        let symbol: String
        switch status {
        case .ready: symbol = "rectangle.on.rectangle"
        case .paused: symbol = "pause.circle"
        default: symbol = "exclamationmark.triangle"
        }
        if item?.button?.toolTip != "CmdTab · \(statusTitle)" {
            item?.button?.toolTip = "CmdTab · \(statusTitle)"
            item?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "CmdTab")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ text: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let entry = menu.addItem(withTitle: text, action: action, keyEquivalent: key)
            entry.target = self
            return entry
        }
        menu.addItem(withTitle: "CmdTab · \(statusTitle)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        for (title, option) in [(strings["restoreAll"], Option.restoreAll), (strings["openEmpty"], .openEmpty)] {
            let entry = add(title, #selector(toggle(_:)))
            entry.representedObject = option.rawValue
            entry.state = option.enabled ? .on : .off
        }
        _ = add(pauseTitle, #selector(pause))
        menu.addItem(.separator())
        _ = add(strings["settings"], #selector(showSettings), ",")
        _ = add(strings["about"], #selector(about))
        menu.addItem(.separator())
        _ = add(strings["quitApp"], #selector(quit), "q")
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let option = Option(rawValue: key) else { return }
        option.enabled.toggle()
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "CmdTab"
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            alert.messageText += " \(version)"
        }
        alert.informativeText = strings["aboutText"]
        let repository = "https://github.com/gonejack/cmdtab"
        let link = NSTextField(labelWithAttributedString: NSAttributedString(
            string: repository, attributes: [.link: repository]
        ))
        link.isSelectable = true
        link.allowsEditingTextAttributes = true
        link.sizeToFit()
        alert.accessoryView = link
        alert.runModal()
    }

    @objc func pause() {
        Option.paused.enabled.toggle()
        restart()
    }

    @objc func quit() { NSApp.terminate(nil) }

    @objc func showSettings(_ sender: NSMenuItem? = nil) {
        guard sender != nil else {
            presentSettings()
            return
        }
        let point = NSEvent.mouseLocation
        // Wait for status-menu tracking and focus restoration to finish.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.presentSettings(fromMenuAt: point) }
        }
    }

    private func presentSettings(fromMenuAt point: NSPoint? = nil) {
        if settings == nil {
            settings = SettingsWindow(app: self)
        }
        settings?.present(fromMenuAt: point)
    }

    func requestAccess() {
        _ = Access.allowed(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refresh()
    }

    func changeLogin(_ enable: Bool) {
        loginFailed = false
        do {
            if enable { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginFailed = true
        }
        login = SMAppService.mainApp.status
        if login == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
