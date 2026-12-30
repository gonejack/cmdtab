import AppKit

/// Keep separate sizes for individual windows, even if their titles or positions change.
struct WindowSizeHistory {
    // A window can outlive CmdTab, but its process and window IDs can repeat after reboot.
    private static let bootSession: String = {
        var bytes = [UInt8](repeating: 0, count: 64)
        var length = bytes.count
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &length, nil, 0) == 0 else {
            return UUID().uuidString
        }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }()

    private struct Archive: Codable {
        let session: String
        let entries: [Entry]
    }

    struct Entry: Codable, Equatable {
        let pid: pid_t
        let window: CGWindowID
        let display: String
        let size: CGSize

        func matches(_ other: Entry) -> Bool {
            pid == other.pid && window == other.window && display == other.display
        }
    }

    private let defaults: UserDefaults
    private let key = "windowSizeHistory"
    private var entries: [Entry] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        guard let data = defaults.data(forKey: key),
              let archive = try? PropertyListDecoder().decode(Archive.self, from: data),
              archive.session == Self.bootSession else { return }
        entries = archive.entries
    }

    static func snapshot(_ windows: [VisibleWindow], displays: [(id: String, bounds: CGRect)]) -> [Entry] {
        let bounds = displays.map(\.bounds)
        return windows.compactMap { window in
            guard let screen = window.display(in: bounds), window.frame != screen,
                  let display = displays.first(where: { $0.bounds == screen }) else { return nil }
            return Entry(pid: window.pid, window: window.id, display: display.id, size: window.frame.size)
        }
    }

    mutating func record(_ snapshot: [Entry]) {
        guard !snapshot.isEmpty else { return }
        let changed = snapshot.filter { !entries.contains($0) }
        guard !changed.isEmpty else { return }
        entries.removeAll { entry in changed.contains { entry.matches($0) } }
        entries = Array((changed + entries).prefix(256))
        let archive = Archive(session: Self.bootSession, entries: entries)
        if let data = try? PropertyListEncoder().encode(archive) {
            defaults.set(data, forKey: key)
        }
    }

    func size(for window: VisibleWindow, on display: String) -> CGSize? {
        entries.first { $0.pid == window.pid && $0.window == window.id && $0.display == display }?.size
    }
}
