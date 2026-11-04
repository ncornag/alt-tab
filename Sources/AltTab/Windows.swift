import AppKit
import ApplicationServices
import SwitcherCore

private let axTimeout: Float = 0.1

/// Live window source. Public API is main-thread only; AX calls always run on background queues.
final class Windows {
    private var titles: [UInt32: String] = [:]
    private var axWindows: [UInt32: (pid: Int32, element: AXUIElement)] = [:]
    private var apps: [Int32: (name: String, icon: NSImage)] = [:]
    private var badges: [String: String] = [:]  // app name → Dock badge
    private let focusQueue = DispatchQueue(label: "focus", qos: .userInteractive)
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    func current() -> [WindowItem] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        // Menu-bar-only (accessory) apps count too when they have a normal window, e.g. a settings window.
        let apps = Set(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited && !$0.isHidden }
            .map(\.processIdentifier))
        return switchableWindows(info, appPIDs: apps, ownPID: ownPID)
    }

    /// Re-reads titles of each app's windows, dropping cached windows the app no longer has.
    func refreshTitles(for pids: Set<Int32>, done: @escaping () -> Void) {
        let group = DispatchGroup()
        for pid in pids {
            _ = app(pid)  // warm name/icon on main, outside the keypress path where possible
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let found = Self.axWindows(of: pid, withTitles: true)
                DispatchQueue.main.async {
                    let ids = Set(found.map(\.id))
                    for (id, cached) in self.axWindows where cached.pid == pid && !ids.contains(id) {
                        self.axWindows[id] = nil
                        self.titles[id] = nil
                    }
                    for w in found {
                        self.axWindows[w.id] = (pid, w.element)
                        self.titles[w.id] = w.title
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main, execute: done)
    }

    /// Re-reads the Dock's badges (unread counts etc.) off the main thread.
    func refreshBadges(done: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.dockBadges()
            DispatchQueue.main.async {
                self.badges = found
                done()
            }
        }
    }

    func badge(for pid: Int32) -> String? {
        badges[app(pid).name]
    }

    /// Drops everything cached for an app that quit.
    func forget(pid: Int32) {
        apps[pid] = nil
        for (id, cached) in axWindows where cached.pid == pid {
            axWindows[id] = nil
            titles[id] = nil
        }
    }

    /// The app name, or the window title when the app has several windows among `items`.
    func title(for ref: WindowItem, among items: [WindowItem]) -> String {
        let name = app(ref.pid).name
        let several = items.filter { $0.pid == ref.pid }.count > 1
        return several ? displayTitle(titles[ref.windowID], appName: name) : name
    }

    func icon(for pid: Int32) -> NSImage {
        app(pid).icon
    }

    private func app(_ pid: Int32) -> (name: String, icon: NSImage) {
        if let cached = apps[pid] { return cached }
        let running = NSRunningApplication(processIdentifier: pid)
        // Icons/<bundle id>.png replaces the system icon, which macOS darkens in dark mode
        let custom = running?.bundleIdentifier
            .flatMap { Bundle.main.url(forResource: $0, withExtension: "png", subdirectory: "Icons") }
            .flatMap(NSImage.init(contentsOf:))
        let entry = (running?.localizedName ?? "", custom ?? running?.icon ?? NSWorkspace.shared.icon(for: .application))
        apps[pid] = entry
        return entry
    }

    func focus(_ ref: WindowItem) {
        let cached = axWindows[ref.windowID]?.element
        focusQueue.async {
            let app = AXUIElementCreateApplication(ref.pid)
            AXUIElementSetMessagingTimeout(app, axTimeout)
            let window = cached ?? Self.axWindows(of: ref.pid, withTitles: false).first { $0.id == ref.windowID }?.element
            if let window {
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            // ponytail: AX activation; if switches get dropped under macOS cooperative activation, use private _SLPSSetFrontProcessWithOptions
            if AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success {
                DispatchQueue.main.async {
                    guard let app = NSRunningApplication(processIdentifier: ref.pid) else { return }
                    // activate() is cooperative since macOS 14 and ignored from a background app; relaunching
                    // an already-running app via NSWorkspace activates it.
                    if let url = app.bundleURL {
                        let config = NSWorkspace.OpenConfiguration()
                        config.activates = true
                        NSWorkspace.shared.openApplication(at: url, configuration: config)
                    } else {
                        app.activate()
                    }
                }
            }
        }
    }

    /// Blocking AX query of the Dock's items (bounded by the messaging timeout); call off the main thread.
    private static func dockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [:] }
        func children(_ el: AXUIElement) -> [AXUIElement] {
            AXUIElementSetMessagingTimeout(el, axTimeout)
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &value)
            return value as? [AXUIElement] ?? []
        }
        func string(_ el: AXUIElement, _ attr: String) -> String? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(el, attr as CFString, &value)
            return value as? String
        }
        var result: [String: String] = [:]
        for list in children(AXUIElementCreateApplication(dock.processIdentifier)) {
            for item in children(list) {
                if let title = string(item, kAXTitleAttribute), let label = string(item, "AXStatusLabel"), !label.isEmpty {
                    result[title] = label
                }
            }
        }
        return result
    }

    /// Blocking AX query (bounded by the messaging timeout); call off the main thread.
    private static func axWindows(of pid: Int32, withTitles: Bool) -> [(id: UInt32, title: String?, element: AXUIElement)] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }
        return windows.compactMap { w in
            AXUIElementSetMessagingTimeout(w, axTimeout)
            var id: CGWindowID = 0
            guard _AXUIElementGetWindow(w, &id) == .success else { return nil }
            var title: CFTypeRef?
            if withTitles { AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &title) }
            return (id, title as? String, w)
        }
    }
}

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError
