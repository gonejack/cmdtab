@preconcurrency import ApplicationServices
import AppKit

@main
struct RecoveryTests {
    @MainActor static func main() async {
        var count = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            count += 1
        }

        let request = Access.options(for: nil, prompt: true)
        let query = Access.options(for: "com.apple.finder", prompt: false)
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        check(request[promptKey] as? Bool == true && query[promptKey] as? Bool == false,
              "Only explicit requests prompt for Accessibility access")
        if #available(macOS 27.3, *) {
            let targetKey = kAXTrustedCheckOptionTargetBundleIdentifier as String
            check(request[targetKey] as? String == kAXTrustedCheckTargetAllApplications as String,
                  "Request access to all apps")
            check(query[targetKey] as? String == "com.apple.finder", "Check access to the target app")
        } else {
            check(request.count == 1 && query.count == 1, "Older systems use global Accessibility access")
        }

        let normal = CGSize(width: 850, height: 609)
        check(!WindowFilter.isWindow(role: "AXWindow", subrole: "AXDesktop", size: normal,
                                    minimized: false), "Desktop is not a document")
        check(!WindowFilter.isWindow(role: "AXWindow", subrole: "AXFloatingWindow", size: normal,
                                    minimized: false), "Floating panel")
        check(!WindowFilter.usable(CGSize(width: 1920, height: 30)), "Menu bar")
        check(!WindowFilter.usable(CGSize(width: 254, height: 90)), "Small helper window")
        check(WindowFilter.isWindow(role: "AXWindow", subrole: "AXStandardWindow",
                                    size: normal, minimized: false), "Document")
        check(WindowFilter.isWindow(role: "AXWindow", subrole: nil, size: .zero, minimized: true),
              "Missing bounds of minimized window")

        var all = Recovery(restoreAll: true, openEmpty: true)
        check(all.next(onScreen: true, minimized: 2, regular: 1) == .restoreAll, "Mixed / restore all")
        check(all.next(onScreen: false, minimized: 2, regular: 0) == .restoreAll, "All minimized")
        var one = Recovery(restoreAll: false, openEmpty: true)
        check(one.next(onScreen: true, minimized: 2, regular: 1) == .done, "Keep visible window")
        check(one.next(onScreen: false, minimized: 2, regular: 0) == .restoreOne, "Restore just one")
        check(one.next(onScreen: true, minimized: 0, regular: 0) == .done, "Quartz visible but AX empty")
        var off = Recovery(restoreAll: false, openEmpty: false)
        check(off.next(onScreen: false, minimized: 0, regular: 0) == .done, "Reopening disabled")

        var slow = Recovery(restoreAll: true, openEmpty: true)
        check(slow.next(onScreen: false, minimized: 0, regular: 0) == .wait, "Wait for activation")
        check(slow.next(onScreen: true, minimized: 0, regular: 1) == .done, "Appeared while waiting")
        var space = Recovery(restoreAll: true, openEmpty: true)
        check(space.next(onScreen: false, minimized: 0, regular: 1) == .raise, "Other Space")
        check(space.next(onScreen: true, minimized: 0, regular: 1) == .done, "Space switch completed")
        var hidden = Recovery(restoreAll: true, openEmpty: true)
        check(hidden.next(onScreen: false, minimized: 0, regular: 2) == .raise, "Try hidden window first")
        check(hidden.next(onScreen: false, minimized: 0, regular: 2) == .reopen, "Hidden helpers remain")
        var delayed = Recovery(restoreAll: true, openEmpty: true)
        check(delayed.next(onScreen: false, minimized: 0, regular: 0) == .wait, "AX late")
        check(delayed.next(onScreen: false, minimized: 1, regular: 0) == .restoreAll, "Minimized discovered")

        for path in ["/System/Library/CoreServices/Finder.app", "/Applications/iTerm.app",
                     "/Applications/DingTalk.app", "/Applications/有 空格 & 标点.app"] {
            var empty = Recovery(restoreAll: true, openEmpty: true)
            check(empty.next(onScreen: false, minimized: 0, regular: 0) == .wait, "First empty result")
            check(empty.next(onScreen: false, minimized: 0, regular: 0) == .reopen, "Confirmed empty")
            let process = Switcher.openCommand(for: URL(filePath: path))
            check(process.executableURL?.path == "/usr/bin/open", "System open")
            check(process.arguments == ["-a", path], "Application path must be a single argument")
        }
        let early = await Switcher.destination(from: 1) { 2 }
        check(early == 2, "Activation before Command-up")
        var late = [1, nil, 2, 2].makeIterator()
        let delayedTarget = await Switcher.destination(from: 1) { late.next() ?? nil }
        check(delayedTarget == 2, "Delayed activation")
        var changing = [2, 3].makeIterator()
        let stale = await Switcher.destination(from: 1) { changing.next() }
        check(stale == nil, "Destination changed while settling")
        let cancelled = Task { await Switcher.destination(from: 1) { 2 } }
        cancelled.cancel()
        check(await cancelled.value == nil, "Superseded switch")
        check(await Switcher.destination(from: 1) { 1 } == nil, "No switch")

        let display = NSRect(x: 0, y: 40, width: 1440, height: 840)
        let settings = NSRect(x: 100, y: 350, width: 372, height: 250)
        check(SettingsWindow.reposition(settings, in: display) == nil, "Preserve the settings position")
        check(SettingsWindow.reposition(settings.offsetBy(dx: 0, dy: 350), in: display) == NSPoint(x: 534, y: 335),
              "Recover an inaccessible title bar")
        let otherDisplay = NSRect(x: -1920, y: -180, width: 1920, height: 1080)
        check(SettingsWindow.reposition(settings, in: otherDisplay) == NSPoint(x: -1146, y: 235),
              "Bring settings to the display containing the status menu")

        check(!Option.focusNext.initial, "Automatic focus transfer is opt-in")
        let last = VisibleWindow(pid: 1, id: 10, frame: settings)
        let sibling = VisibleWindow(pid: 1, id: 11, frame: settings.offsetBy(dx: 300, dy: 0))
        let remoteSibling = VisibleWindow(pid: 1, id: 12, frame: settings.offsetBy(dx: -700, dy: 0))
        let across = VisibleWindow(pid: 1, id: 13, frame: settings.offsetBy(dx: -375, dy: 0))
        let edge = VisibleWindow(pid: 2, id: 20, frame: settings.offsetBy(dx: -472, dy: 0))
        let recent = VisibleWindow(pid: 3, id: 30, frame: settings)
        let front = VisibleWindow(pid: 4, id: 40, frame: settings)
        let panel = VisibleWindow(pid: 5, id: 50, frame: settings)
        let moved = VisibleWindow(pid: 1, id: 10, frame: remoteSibling.frame)
        check(last.display(in: [otherDisplay, display]) == display, "Use the source window's display")
        check(across.display(in: [display, otherDisplay]) == otherDisplay, "Use the largest overlap")
        check(!edge.isVisible(on: display), "Touching the display edge is not visible")
        func next(_ windows: [VisibleWindow], history: [pid_t] = [1, 5, 2, 3, 4]) -> VisibleWindow? {
            last.successor(in: windows, on: display, recent: history) { $0 != panel.pid }
        }
        check(next([last, front]) == nil, "Closing one tab or cancelling closure keeps focus")
        check(next([moved, front]) == nil, "Moving a window does not transfer focus")
        check(next([sibling, recent]) == nil, "A second window remains on this display")
        check(next([remoteSibling, recent]) == recent, "A window on another display does not block transfer")
        check(next([front, panel, edge, recent]) == recent, "Skip non-apps and other screens in recent order")
        check(next([recent, front], history: [1, 4, 3]) == front, "Use most recently activated visible app")
        check(next([edge, front, recent], history: []) == front, "Fall back to front-to-back order")
        check(next([panel, edge]) == nil, "No eligible visible app")
        check(next([]) == nil, "Empty desktop")

        let dock = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let external = CGRect(x: 1512, y: -389, width: 1920, height: 1080)
        check(!Option.moveToDisplay.initial, "Moving windows across displays is opt-in")
        let placement = WindowPlacement(bounds: dock, frame: dock,
                                        visibleFrame: CGRect(x: 0, y: 78, width: 1512, height: 871))
        func target(_ visible: [VisibleWindow], others: [VisibleWindow] = [],
                    on screen: CGRect = dock) -> WindowPlacement.Target? {
            WindowPlacement.target(on: screen, visible: visible) {
                others.map { SpaceWindow(window: $0, title: "") }
            }
        }
        check(target([]) == nil, "Nothing to move when no windows are visible")
        check(target([remoteSibling, last]) == nil, "Keep a local window behind a remote one")
        check(target([across]) == nil, "Leave a window spanning both displays in place")
        check(target([edge]) == .move(edge), "A window touching the edge is still on the other display")
        check(target([remoteSibling, moved]) == .move(remoteSibling), "Move only the frontmost window")
        check(SpaceWindow.otherIDs(all: [10, 11, 12, 11, 0, 13], current: [10, 12]) == [11, 13],
              "Keep other Spaces in order, excluding duplicates and windows on all Spaces")
        check(SpaceWindow.otherIDs(all: [10, 11], current: [10, 11]).isEmpty, "Single desktop")
        await checkSpaceSwitching(check)
        let sameFrame = VisibleWindow(pid: last.pid, id: 15, frame: last.frame)
        let extras = [remoteSibling, sameFrame, sibling].map { SpaceWindow(window: $0, title: "") }
        let element = AXUIElementCreateSystemWide()
        let focused = AppWindow(element: element, title: "A", frame: last.frame, minimized: false, focused: true)
        let minimized = AppWindow(element: element, title: "B", frame: nil, minimized: true, focused: false)
        let published = AppWindow(element: element, title: "C", frame: sibling.frame, minimized: false, focused: false)
        let choices = WindowChoice.merge([focused, minimized, published], with: extras, on: dock) { window in
            switch window.title {
            case "A": last.id
            case "C": sibling.id
            default: nil
            }
        }
        check(choices.count == 4 && choices.firstIndex(where: \.focused) == 0,
              "Append local Spaces without duplicating AX windows or losing the cycle starting point")
        guard case .window(let kept, _) = choices[1], case .space(let extra, false) = choices[2],
              case .space(let named, false) = choices[3] else { preconditionFailure("Unexpected cycle order") }
        check(kept.minimized && extra.window == sameFrame, "Keep minimized windows and distinct windows at the same position")
        check(named.window == sibling && named.title == published.title, "Use the AX title for a known Space window")
        let now = ContinuousClock.now
        guard let repeatCycle = RecentCycle(choices, selected: 2, now: now),
              case .space(let back, false) = repeatCycle.windows[0],
              case .window(let docked, _) = repeatCycle.windows[1],
              case .space(let active, true) = repeatCycle.windows[2]
        else { preconditionFailure("Missing destinations for a repeated window switch") }
        check(repeatCycle.canResume(last.pid, now: now + .milliseconds(120)) && repeatCycle.selected == 2,
              "A quick repeat advances from the last choice while AX still reports the old focus")
        check(back.window == last && active.window == sameFrame && docked.minimized,
              "Switch back by ID even when both desktop windows have identical bounds")
        check(!repeatCycle.canResume(last.pid + 1, now: now) && !repeatCycle.canResume(last.pid, now: now + .seconds(2)),
              "Discard a stale list or a list from another app")
        check(RecentCycle(choices, selected: 1) == nil, "Minimized windows use the normal restore path")
        let singleDisplay = WindowChoice.merge([focused], with: extras, on: dock) { _ in last.id }
        check(singleDisplay.count == 3, "Cycle other desktops on the focused display and skip remote desktops")
        check(WindowChoice.merge([focused], with: [], on: dock) { _ in nil }.count == 1,
              "Leave the original window list alone on a single desktop")
        let twin = AppWindow(element: element, title: "D", frame: last.frame, minimized: false, focused: false)
        let matched = WindowPlacement.match(sameFrame, in: [focused, twin]) { $0.focused ? last.id : sameFrame.id }
        check(matched?.title == twin.title, "Move the visible window even when its twin reports focus")
        check(WindowPlacement.match(sameFrame, in: [focused]) { _ in last.id } == nil,
              "A matching frame cannot override a conflicting window ID")
        check(WindowPlacement.match(last, in: [twin, focused]) { _ in nil }?.focused == true,
              "Preserve focused-frame matching if AX cannot provide window IDs")
        check(target([remoteSibling], others: [last]) == .otherSpace(last),
              "Prefer another Space on this display to moving a remote window")
        check(target([], others: [remoteSibling, last, sibling]) == .otherSpace(last),
              "Visit a local Space even when AX and the current desktop have no windows")
        check(target([remoteSibling], others: [across]) == .otherSpace(across),
              "A partial overlap on another Space counts as local")
        check(target([remoteSibling], others: [moved]) == .move(remoteSibling),
              "A remote Space does not block moving a visible remote window")
        check(target([], others: [remoteSibling]) == nil, "Never move an off-Space window")
        check(WindowPlacement.target(on: dock, visible: [last], otherSpaces: {
            preconditionFailure("Do not query other Spaces when a local window is visible")
        }) == nil, "Prefer the current desktop to any other Space")
        check(WindowPlacement.target(on: dock, visible: [remoteSibling], otherSpaces: { nil }) == nil,
              "A failed Space query cannot authorize a move")
        check(placement.origin(for: normal) == CGPoint(x: 331, y: 164), "Center between the menu bar and Dock")
        check(placement.origin(for: external.size) == CGPoint(x: 0, y: 33), "Keep an oversized title bar accessible")
        let raisedDisplay = WindowPlacement(bounds: external,
                                            frame: CGRect(x: 1512, y: 291, width: 1920, height: 1080),
                                            visibleFrame: CGRect(x: 1572, y: 291, width: 1860, height: 1050))
        check(raisedDisplay.origin(for: CGSize(width: 900, height: 600)) == CGPoint(x: 2052, y: -134),
              "Convert a raised display with a left Dock to AX coordinates")
        check(target([last], on: external) == .move(last), "Move from primary to secondary too")
        let raisedWindow = VisibleWindow(pid: 1, id: 14, frame: CGRect(x: 1600, y: -345, width: 400, height: 310))
        check(target([last], others: [sibling, raisedWindow], on: external) == .otherSpace(raisedWindow),
              "Find the window on an external display above the primary display")

        // Move to Next Display in Raycast 2.18.1, measured in points on 2x and 1x screens.
        let laptopArea = CGSize(width: 1512, height: 871)
        let monitorArea = CGSize(width: 1920, height: 1050)
        let monitor = WindowPlacement(bounds: external,
                                      frame: CGRect(x: 1512, y: 291, width: 1920, height: 1080),
                                      visibleFrame: CGRect(origin: CGPoint(x: 1512, y: 291), size: monitorArea))
        let sample = CGSize(width: 800, height: 600)
        check(monitor.size(for: sample, from: laptopArea) == CGSize(width: 1016, height: 723),
              "Scale width and height independently on the larger screen")
        check(placement.size(for: sample, from: monitorArea) == CGSize(width: 630, height: 498),
              "Shrink even if the original window would fit on the smaller screen")
        check(placement.size(for: monitorArea, from: monitorArea) == laptopArea, "Maximized on smaller display")
        check(monitor.size(for: laptopArea, from: laptopArea) == monitorArea, "Maximized on larger display")
        check(placement.size(for: CGSize(width: 960, height: 1050), from: monitorArea)
              == CGSize(width: 756, height: 871), "A half-width window stays half-width")
        check(placement.size(for: CGSize(width: 1750, height: 700), from: monitorArea)
              == CGSize(width: 1378, height: 581), "Round the scaled size to whole points")
        for (app, outer, inner) in [
            ("Finder", CGSize(width: 918, height: 588), CGSize(width: 723, height: 488)),
            ("QQ", CGSize(width: 1041, height: 712), CGSize(width: 820, height: 591))
        ] {
            check(placement.size(for: outer, from: monitorArea) == inner, "\(app) moved to built-in display")
            check(monitor.size(for: inner, from: laptopArea) == outer, "\(app) moved back to external display")
        }
        check(placement.origin(for: CGSize(width: 756, height: 871)) == CGPoint(x: 378, y: 33),
              "Keep the scaled window centered even if it was against an edge")
        check(placement.size(for: sample, from: laptopArea) == sample, "Equal work areas preserve size")
        check(placement.size(for: external.size, from: laptopArea) == laptopArea, "Cap oversized windows")
        check(placement.size(for: sample, from: .zero) == nil, "Ignore a missing source work area")

        func finder(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> VisibleWindow {
            VisibleWindow(pid: 1, id: 10, frame: CGRect(x: x, y: y, width: width, height: height))
        }
        let original = finder(2022, -130, 918, 588)
        let suite = "local.cmdtab.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var history = WindowSizeHistory(defaults: defaults)
        let screens = [(id: "laptop", bounds: dock), (id: "monitor", bounds: external)]
        let second = VisibleWindow(pid: 1, id: 11, frame: CGRect(x: 1650, y: -280, width: 1030, height: 700))
        let leaving = WindowSizeHistory.snapshot([original, second], displays: screens)
        check(history.size(for: original, on: "monitor") == nil, "Capturing a cancelled switch saves nothing")
        history.record(leaving)
        check(history.size(for: second, on: "monitor") == second.frame.size, "Remember each outgoing window")
        check(history.size(for: original, on: "laptop") == nil, "No record on an unvisited display")
        check(history.size(for: VisibleWindow(pid: 2, id: original.id, frame: original.frame), on: "monitor") == nil,
              "Do not reuse another process's size")
        let adjusted = finder(140, 130, 1110, 720)
        history.record(WindowSizeHistory.snapshot([adjusted], displays: screens))
        let prior = history.size(for: adjusted, on: "monitor")
        check(monitor.size(for: adjusted.frame.size, from: laptopArea, remembered: prior) == original.frame.size,
              "Restore the monitor's size ahead of proportional scaling")
        check(placement.size(for: original.frame.size, from: monitorArea,
                             remembered: history.size(for: original, on: "laptop")) == adjusted.frame.size,
              "Remember the manually adjusted size on the laptop independently")
        let changed = finder(200, 125, 940, 610)
        history.record(WindowSizeHistory.snapshot([changed], displays: screens))
        let reloaded = WindowSizeHistory(defaults: defaults)
        check(reloaded.size(for: original, on: "laptop") == changed.frame.size, "Keep the last size across CmdTab restarts")
        check(reloaded.size(for: original, on: "monitor") == original.frame.size, "Keep the other display's record")
        check(placement.size(for: normal, from: monitorArea, remembered: CGSize(width: 1800, height: 700))
              == CGSize(width: 1512, height: 700), "Limit saved sizes to the current work area")
        check(placement.size(for: sample, from: monitorArea, remembered: .zero)
              == placement.size(for: sample, from: monitorArea), "Ignore invalid saved sizes")
        let spanning = finder(1250, 55, 900, 500)
        history.record(WindowSizeHistory.snapshot([spanning], displays: screens))
        check(history.size(for: spanning, on: "monitor") == spanning.frame.size,
              "Associate a spanning window with the display containing the largest part")
        check(WindowSizeHistory.snapshot([finder(0, 0, 1512, 982), finder(-900, -400, 800, 600)],
                                         displays: screens).isEmpty, "Ignore full-screen and off-display frames")

        // Quartz keeps the same window ID as Finder shrinks across displays into the Dock.
        var snapshot = WindowSnapshot()
        snapshot.observe(original)
        snapshot.observe(finder(1326, 138, 1370, 589))
        snapshot.observe(finder(1213, 598, 402, 360))
        snapshot.observe(finder(1210, 794, 105, 164))
        guard let before = snapshot.window, let screen = before.display(in: [dock, external]) else {
            preconditionFailure("Lost the source window during minimization")
        }
        check(screen == external, "A late minimize notification must use the pre-animation display")
        let local = VisibleWindow(pid: 2, id: 20, frame: original.frame)
        check(before.successor(in: [recent, local], on: screen, recent: [3, 2]) { _ in true } == local,
              "Keep focus on the original display even when the most recent app is on the Dock display")
        check(before.successor(in: [recent], on: screen, recent: [3]) { _ in true } == nil,
              "Do not switch to the Dock display when the original display is empty")
        snapshot.observe(nil)
        check(snapshot.window == nil, "Clear the snapshot after the window disappears")
        snapshot.observe(last)
        snapshot.observe(moved)
        snapshot.observe(moved)
        check(snapshot.window == moved, "Follow an actual move to another display once the frame settles")
        snapshot.observe(sibling)
        check(snapshot.window == sibling, "Track a different focused window immediately")

        check(AppLanguage.system.resolved(preferences: ["en-CN", "zh-Hans-CN"]) == .english, "English first")
        check(AppLanguage.system.resolved(preferences: ["zh-Hans-CN", "en-US"]) == .chinese, "Chinese first")
        check(AppLanguage.system.resolved(preferences: ["de", "zh-Hant-TW"]) == .chinese, "Next supported language")
        check(AppLanguage.system.resolved(preferences: ["fr"]) == .english, "Fallback to English")
        check(AppLanguage.english.resolved(preferences: ["zh"]) == .english, "English override")
        check(AppLanguage.chinese.resolved(preferences: ["en"]) == .chinese, "Chinese override")
        let en = Strings(.english)
        let zh = Strings(.chinese)
        check(en["general"] == "General" && zh["general"] == "通用", "General tab")
        check(en["switching"] == "Window Switching" && zh["switching"] == "窗口切换", "Window switching tab")
        check(en.windowCount(1) == "1 window" && en.windowCount(3) == "3 windows", "English counts")
        check(zh.windowCount(1) == "1 个窗口" && zh.windowCount(3) == "3 个窗口", "Chinese counts")
        for table in ["Localizable", "InfoPlist"] {
            func translations(_ language: AppLanguage) -> [String: String] {
                guard let url = Bundle.main.url(forResource: table, withExtension: "strings",
                                                subdirectory: nil, localization: language.rawValue),
                      let data = try? Data(contentsOf: url),
                      let values = try? PropertyListDecoder().decode([String: String].self, from: data)
                else { return [:] }
                return values
            }
            let english = translations(.english), chinese = translations(.chinese)
            check(!english.isEmpty && english.keys == chinese.keys, "Matching keys in \(table)")
            check(english.allSatisfy { key, value in
                !value.isEmpty && chinese[key]?.isEmpty == false && chinese[key] != value
            }, "Translations in \(table)")
        }
        print("Passed \(count) checks")
    }
}
