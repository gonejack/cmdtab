import AppKit

extension RecoveryTests {
    @MainActor static func checkSpaceSwitching(_ check: (Bool, String) -> Void) async {
        // Separate Spaces on each display. The external display has one desktop
        // and two full-screen windows. IDs deliberately differ from display order.
        func route(_ current: UInt64, to target: UInt64) -> SpaceRoute? {
            let laptop: [String: Any] = [
                "Display Identifier": "laptop", "Current Space": ["id64": UInt64(1)],
                "Spaces": [UInt64(1), 10].map { ["id64": $0, "type": $0 == 1 ? 0 : 4] }
            ]
            let external: [String: Any] = [
                "Display Identifier": "external", "Current Space": ["ManagedSpaceID": current],
                "Spaces": [UInt64(1225), 1356, 1352].map {
                    ["ManagedSpaceID": $0, "type": $0 == 1225 ? 0 : 4]
                }
            ]
            return SpaceRoute(displays: [laptop, external], membership: [target])
        }
        let fullScreen = route(1356, to: 1352)
        check(fullScreen?.display == "external" && fullScreen?.direction == .right && fullScreen?.steps == [1352],
              "Choose the next full-screen Space by position on the correct display")
        check(route(1352, to: 1225)?.steps == [1356, 1225], "Include intervening full-screen Spaces")
        check(route(1352, to: 10)?.display == "laptop", "Use the display that owns the target Space")
        check(route(1225, to: 1225)?.steps == [], "No shortcut if the system has already switched")
        check(route(1352, to: 99) == nil, "Do not switch for a missing Space")
        check(route(1352, to: 1)?.desktopHotKey == 118 && route(1352, to: 1225)?.desktopHotKey == 119,
              "Number desktops across displays and skip the full-screen Space on the laptop")
        check(fullScreen?.desktopHotKey == nil, "Full-screen Spaces have no numbered shortcut")
        let fallback = route(1352, to: 1225)?.shortcut { key in key == 79 ? (123, .maskControl) : nil }
        check(fallback?.direct == false && fallback?.code == 123, "Use arrows when Switch to Desktop 2 is disabled")
        let fullscreenKey = fullScreen?.shortcut { key in key == 81 ? (124, .maskControl) : nil }
        check(fullscreenKey?.code == 124 && fullscreenKey?.direct == false, "Full-screen targets still use arrows")

        // Moving a regular window from the laptop onto a full-screen display
        // leaves it on that display's ordinary desktop. Membership can lag AX.
        var memberships = [route(1352, to: 1), nil, route(1352, to: 1225)].makeIterator()
        let relocated = await Switcher.routeAfterMove(to: "external") { memberships.next() ?? nil }
        check(relocated?.display == "external" && relocated?.steps == [1356, 1225],
              "Wait for the moved window's own desktop on the destination display")
        let local = await Switcher.routeAfterMove(to: "external") { route(1225, to: 1225) }
        check(local == nil, "Leave the window alone when it moved onto the active desktop")
        let unmoved = await Switcher.routeAfterMove(to: "external") { route(1352, to: 10) }
        check(unmoved == nil, "Never follow the old display, even if its desktop is inactive")
        let interruptedMove = Task {
            await Switcher.routeAfterMove(to: "external") {
                withUnsafeCurrentTask { $0?.cancel() }
                return nil
            }
        }
        check(await interruptedMove.value == nil, "New input cancels the wait for window membership")
        let redirected = await SpaceNavigator().navigate(for: 12, from: relocated,
            read: { route(1352, to: 10) }, animating: { _ in false },
            step: { _ in preconditionFailure("The moved window has left the destination display") })
        check(!redirected, "Recheck the move destination before sending a shortcut")

        var queried: [Int32] = []
        var desktop: UInt64 = 1352
        let jumped = await SpaceNavigator().navigate(for: 12, from: relocated, read: { route(desktop, to: 1225) },
                                                    animating: { _ in false }, step: { plan in
            let shortcut = plan.shortcut { key in
                queried.append(key)
                return key == 119 ? (19, [.maskControl, .maskAlternate]) : nil
            }
            guard let shortcut, shortcut.direct, shortcut.code == 19,
                  shortcut.flags == [.maskControl, .maskAlternate] else { return false }
            desktop = plan.target
            return true
        })
        check(jumped && desktop == 1225 && queried == [119],
              "One remapped desktop shortcut skips all intervening Spaces")

        var current: UInt64 = 1352
        var sent: [SpaceRoute.Direction] = []
        var animating = true
        let switched = await SpaceNavigator().navigate(for: 12, read: { route(current, to: 1225) }, animating: { _ in
            defer { animating = false }
            return animating
        }, step: { plan in
            sent.append(plan.direction)
            current = plan.steps[0]
            animating = true
            return true
        })
        check(switched && current == 1225 && sent == [.left, .left], "Confirm each hop before posting the next")
        var sliding = true
        var reversed = false
        let returned = await SpaceNavigator().navigate(for: 12, read: { route(current, to: 1225) }, animating: { _ in
            guard sliding else { return false }
            sliding = false
            current = 1356
            return true
        }, step: { next in
            reversed = next.direction == .left
            current = 1225
            return true
        })
        check(returned && reversed, "A reverse request during a slide must use the incoming desktop as its origin")
        // The OS can stop reporting animation before updating Current Space.
        // A replacement request sees the old desktop for several more frames.
        let navigator = SpaceNavigator()
        var position: UInt64 = 1352
        var arrows: [SpaceRoute.Direction] = []
        let first = Task {
            await navigator.navigate(for: 12, read: { route(position, to: 1356) }, animating: { _ in false }, step: { plan in
                arrows.append(plan.direction)
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            })
        }
        check(await first.value == false, "Interrupt the visit after the first shortcut was sent")
        check(navigator.switchingPID == 12, "Keep the app while an intermediate desktop owns the keyboard")
        var polls = 0
        let back = await navigator.navigate(for: 12, read: {
            polls += 1
            if polls == 1 { return nil }
            if polls == 5 { position = 1356 }
            return route(position, to: 1352)
        }, animating: { _ in false }, step: { plan in
            arrows.append(plan.direction)
            position = plan.steps[0]
            return true
        })
        check(back && arrows == [.left, .right] && position == 1352,
              "A rapid second press must wait for the first arrow, then reverse it exactly once")
        check(navigator.switchingPID == nil, "Release the previous app when the transition finishes")
        let done = await SpaceNavigator().navigate(for: 12, read: { route(1225, to: 1225) }, animating: { _ in false },
                                           step: { _ in preconditionFailure("Already at destination") })
        check(done, "Focus the local window when macOS completed the switch first")
        let failed = await SpaceNavigator().navigate(for: 12, read: { fullScreen }, animating: { _ in false }, step: { _ in false })
        check(!failed, "Never treat a disabled system shortcut as a successful switch")
        var attempts = 0
        let stalled = await SpaceNavigator().navigate(for: 12, read: { route(1352, to: 1225) }, animating: { _ in false }, step: { _ in
            attempts += 1
            return true
        })
        check(!stalled && attempts == 1, "A successful request without a desktop change must not advance or focus")
        let interrupted = Task {
            await SpaceNavigator().navigate(for: 12, read: { route(1352, to: 1225) }, animating: { _ in false }, step: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            })
        }
        check(await interrupted.value == false, "A new user action interrupts an in-flight desktop transition")
        var target: UInt64 = 1225
        let moved = await SpaceNavigator().navigate(for: 12, read: { route(1352, to: target) }, animating: { _ in false },
                                            step: { _ in target = 10; return true })
        check(!moved, "Stop if the target moves to another display")
        let cancelled = Task {
            await SpaceNavigator().navigate(for: 12, read: { fullScreen }, animating: { _ in false }, step: { _ in
                preconditionFailure("A cancelled visit cannot post a shortcut")
            })
        }
        cancelled.cancel()
        check(await cancelled.value == false, "A new switch cancels navigation")

        // Build the events but never post them in the test suite.
        let events = SpaceActivation.keyEvents(code: 123, flags: [.maskControl, .maskSecondaryFn]) ?? []
        check(events.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [59, 123, 123, 59],
              "Control surrounds the arrow key")
        check(events.map(\.type) == [.flagsChanged, .keyDown, .keyUp, .flagsChanged],
              "Emit both modifier transitions")
        check(events[1].flags == [.maskControl, .maskNumericPad, .maskSecondaryFn] && events[3].flags.isEmpty,
              "Match physical arrow flags and release Control")
        check(events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == SpaceActivation.eventTag },
              "Generated events cannot cancel their own visit")
        let custom = SpaceActivation.keyEvents(code: 18, flags: [.maskAlternate, .maskCommand]) ?? []
        check(custom.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [58, 55, 18, 18, 55, 58]
              && custom[2].flags == [.maskAlternate, .maskCommand], "Use remapped system shortcuts")

        // Two screens can have Chrome windows while Chrome already owns the front process.
        var records: [[UInt8]] = []
        let sentPair = SpaceActivation.sendKeyWindowEvents(70) { records.append($0); return true }
        check(sentPair && records.map { $0[8] } == [1, 2], "Complete the key-window request with mouse up")
        check(records.allSatisfy { record in
            record.withUnsafeBytes { buffer in
                buffer.loadUnaligned(fromByteOffset: 0x3c, as: CGWindowID.self) == 70 &&
                stride(from: 0x10, through: 0x28, by: 8).allSatisfy { offset in
                    let coordinate = buffer.loadUnaligned(fromByteOffset: offset, as: Double.self)
                    return coordinate.isFinite && coordinate < -100_000
                }
            }
        }, "Both events target the chosen window at finite points outside its content")
        var rejected = 0
        let accepted = SpaceActivation.sendKeyWindowEvents(70) { _ in rejected += 1; return false }
        check(!accepted && rejected == 1, "Do not send an unmatched mouse-up when delivery fails")

        var checks: [Bool] = []
        var retries = 0
        let recovered = await Switcher.confirmFocus(active: { true }, check: { repair in
            checks.append(repair)
            // The application initially picks the right window, then reverts to its sibling.
            return checks.count == 1 || retries == 1
        }, covered: { false }, retry: { retries += 1; return true })
        check(recovered && checks == [true, false, false] && retries == 1,
              "Recheck an initially focused window and recover from a delayed switch to another display")
        let stable = await Switcher.confirmFocus(active: { true }, check: { _ in true }, covered: { false },
                                                retry: { preconditionFailure("Already focused") })
        check(stable, "No repeat activation when keyboard focus stays on the target")
        let chrome = VisibleWindow(pid: 12, id: 70, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let finder = VisibleWindow(pid: 13, id: 90, frame: CGRect(x: 400, y: 0, width: 600, height: 450))
        let remote = VisibleWindow(pid: 14, id: 91, frame: CGRect(x: 800, y: 0, width: 1200, height: 800))
        let localDisplay = CGRect(x: 0, y: 0, width: 800, height: 600)
        guard let incoming = route(1352, to: 1225) else { preconditionFailure("Missing desktop") }
        check(incoming.isCovered(chrome, in: [finder, chrome]) { _ in incoming },
              "Raise Chrome before switching when Finder covers it on Desktop 2")
        check(!incoming.isCovered(chrome, in: [chrome, finder]) { _ in incoming },
              "Skip the preliminary request when Chrome is already above Finder")
        check(!incoming.isCovered(chrome, in: [finder, chrome]) { _ in route(1352, to: 1356) },
              "Overlapping full-screen windows on other Spaces do not cover Chrome")
        check(!incoming.isCovered(chrome, in: [finder]) { _ in incoming },
              "Never send a preliminary request to a closed or minimized window")
        let sibling = VisibleWindow(pid: chrome.pid, id: 73, frame: remote.frame)
        check(!incoming.isCovered(chrome, in: [finder, sibling]) { _ in incoming },
              "The remote Chrome window cannot replace the local target")
        // The incoming desktop is drawn while the outgoing one is still
        // current. Send once on the first visible frame, then verify arrival.
        var frame = 0
        var entered: [Int] = []
        var landed: [Int] = []
        let staged = await Switcher.nativeLanding(from: 1352, to: 1225, current: {
            frame += 1
            return frame < 6 ? 1352 : 1225
        }, entering: {
            guard frame >= 2 else { return false }
            entered.append(frame)
            return true
        }, select: { _ in landed.append(frame); return chrome })
        check(staged == chrome && entered == [2] && landed == [6],
              "Select Chrome once at the start of the slide, before the desktop ID changes")
        let interruptedSlide = Task {
            await Switcher.nativeLanding(from: 1352, to: 1225, current: { 1352 }, entering: {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }, select: { _ in preconditionFailure("Cannot take focus after a new keypress") })
        }
        check(await interruptedSlide.value == nil, "Cancel the focus check when the user interrupts the slide")
        var steps: [UInt64] = [1352, 1356, 1225]
        let direct = await Switcher.nativeLanding(from: 1352, to: 1225, current: { steps.removeFirst() },
                                                 select: { space in
            precondition(space == 1225, "Never activate the window on an intermediate Space")
            return chrome
        })
        check(direct == chrome && steps.isEmpty, "Grab the selected window at the first target frame")
        // Finder is still visible above Chrome when WindowServer makes Chrome
        // frontmost. Correct the process before Chrome reorders its windows.
        var nativeSpaces: [UInt64] = [1352, 1225, 1225]
        let landing = await Switcher.nativeLanding(from: 1352, current: { nativeSpaces.removeFirst() },
                                                  select: { _ in
            Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: [finder, chrome], active: false)
        })
        check(landing == finder && nativeSpaces.count == 1,
              "Act on the first changed Space sample, before the previous app raises its window")
        var samples = 0
        let late = await Switcher.nativeLanding(from: 1352, current: { 1225 }, select: { _ in
            samples += 1
            return Switcher.nativeTarget(for: finder.pid, on: localDisplay,
                                         visible: [finder, chrome], active: samples == 1)
        })
        check(late == finder && samples == 2, "Catch a foreground change that lags the Space ID")
        var transient: [UInt64] = [1225, 1356]
        let superseded = await Switcher.nativeLanding(from: 1352, current: { transient.removeFirst() },
                                                     select: { $0 == 1225 ? nil : finder })
        check(superseded == nil, "Never follow a second Space change to recover the first one")
        let correct = await Switcher.nativeLanding(from: 1352, current: { 1225 }, select: { _ in
            Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: [finder, chrome], active: true)
        })
        check(correct == nil, "Do not activate Finder again if it remains in front")
        let interruptedLanding = Task {
            await Switcher.nativeLanding(from: 1352, current: { 1225 }, select: { _ in finder })
        }
        interruptedLanding.cancel()
        check(await interruptedLanding.value == nil, "A new input cancels the native focus correction")
        let otherFinder = VisibleWindow(pid: finder.pid, id: 92, frame: remote.frame)
        let stacked = [otherFinder, chrome, finder]
        check(Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: stacked, active: false) == finder,
              "Preserve Finder as the destination after the native transition puts Chrome on top")
        check(Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: stacked, active: true) == finder,
              "Raise the local Finder window even if Finder is active")
        check(Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: [finder, chrome], active: true) == nil,
              "Do not activate an already focused, unobscured window again")
        check(Switcher.nativeTarget(for: finder.pid, on: localDisplay, visible: [otherFinder, chrome], active: false) == nil,
              "Never follow a window onto a different display when correcting native focus")
        check(chrome.isCovered(in: [remote, finder, chrome]), "Finder overlaps the focused Chrome window")
        check(!chrome.isCovered(in: [remote, chrome, finder]), "Ignore remote windows and windows behind Chrome")
        var raises = 0
        let raised = await Switcher.confirmFocus(active: { true }, check: { repair in
            if repair { raises += 1 }
            return true
        }, covered: { raises < 2 }, retry: { preconditionFailure("Chrome already has keyboard focus") })
        check(raised && raises == 2, "Raise the focused window again when Finder comes to the front late")
        var active = true
        let abandoned = await Switcher.confirmFocus(active: { active }, check: { repair in
            if !repair { active = false }
            return false
        }, covered: { false }, retry: { preconditionFailure("The user has switched away") })
        check(!abandoned, "Never take focus back after another app becomes active during an AX query")
    }
}
