import AppKit
import OSLog

private let log = Logger(subsystem: "local.cmdtab.CmdTab", category: "Switching")

@MainActor
final class Switcher {
    private var pending: Task<Void, Never>?
    private var opened: [pid_t: ContinuousClock.Instant] = [:]

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    func switched(from source: NSRunningApplication) {
        cancel()
        pending = Task {
            let destination = await Self.destination(from: source) {
                let app = NSWorkspace.shared.frontmostApplication
                return app?.activationPolicy == .regular ? app : nil
            }
            guard let app = destination, app != .current, current(app) else { return }
            if Option.minimizePrevious.enabled, let windows = Windows.list(source), current(app) {
                Windows.minimize(windows, all: Option.restoreAll.enabled)
            }
            await reveal(app)
        }
    }

    /// Activation can precede Command-up or arrive several frames later. Never follow a
    /// second focus change into an unrelated app while waiting for the first one to settle.
    static func destination<App: Equatable>(from source: App, front: () -> App?) async -> App? {
        for _ in 0..<10 {
            guard await delay(65) else { return nil }
            guard let app = front(), app != source else { continue }
            guard await delay(55), app == front() else { return nil }
            return app
        }
        return nil
    }

    func revealCurrent(_ app: NSRunningApplication) {
        cancel()
        pending = Task { await reveal(app) }
    }

    private func current(_ app: NSRunningApplication) -> Bool {
        !Task.isCancelled && !app.isTerminated && app == NSWorkspace.shared.frontmostApplication
    }

    private static func delay(_ ms: Int) async -> Bool {
        do {
            try await Task.sleep(for: .milliseconds(ms))
            return true
        } catch { return false }
    }

    private func reveal(_ app: NSRunningApplication) async {
        let pid = app.processIdentifier
        opened = opened.filter { $0.value.duration(to: .now) < .seconds(2) }
        var policy = Recovery(restoreAll: Option.restoreAll.enabled,
                              openEmpty: Option.openEmpty.enabled && opened[pid] == nil)
        var failures = 0
        while current(app) {
            guard let windows = Windows.list(app), let visible = Windows.onScreen(app) else {
                failures += 1
                guard failures < 3, await Self.delay(150) else {
                    log.warning("Window query unavailable for PID \(pid)")
                    return
                }
                continue
            }
            let minimized = windows.filter(\.minimized)
            guard current(app) else { return }
            let action = policy.next(onScreen: visible, minimized: minimized.count,
                                     regular: windows.count - minimized.count)
            log.debug("PID \(pid) onScreen=\(visible) minimized=\(minimized.count) regular=\(windows.count - minimized.count) action=\(String(describing: action), privacy: .public)")
            switch action {
            case .done:
                return
            case .restoreAll, .restoreOne:
                let targets = action == .restoreOne ? Array(minimized.prefix(1)) : minimized
                for window in targets.reversed() where current(app) {
                    window.element.set(kAXMinimizedAttribute, kCFBooleanFalse)
                }
                if !visible, current(app) { targets.first?.element.perform(kAXRaiseAction) }
                return  // An animation in progress must never fall through to creation.
            case .wait:
                guard await Self.delay(140) else { return }
            case .raise:
                windows.first(where: { !$0.minimized })?.raise()
                guard await Self.delay(320) else { return }
            case .reopen:
                guard Option.openEmpty.enabled, let url = app.bundleURL, current(app) else { return }
                do {
                    try Self.openCommand(for: url).run()
                    opened[pid] = .now
                } catch {
                    log.error("Could not run open for PID \(pid): \(error.localizedDescription)")
                }
                return
            }
        }
    }

    // Pass the exact .app path as one argument. No shell expansion, keystrokes or second instance.
    static func openCommand(for url: URL) -> Process {
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/open")
        command.arguments = ["-a", url.path(percentEncoded: false)]
        command.terminationHandler = { process in
            if process.terminationStatus != 0 {
                log.error("open -a exited with status \(process.terminationStatus)")
            }
        }
        return command
    }
}
