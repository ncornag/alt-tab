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
        // a helper app inside another app's bundle shows as that app (Steam's window belongs to Steam Helper)
        let outer = running?.bundleURL.flatMap(Self.enclosingApp)
        let bundleURL = outer?.bundleURL ?? running?.bundleURL
        // Icons/<bundle id>.png replaces the system icon; otherwise the light icon, whatever the system icon style
        let custom = (outer?.bundleIdentifier ?? running?.bundleIdentifier)
            .flatMap { Bundle.main.url(forResource: $0, withExtension: "png", subdirectory: "Icons") }
            .flatMap(NSImage.init(contentsOf:))
        let icon = custom ?? bundleURL.flatMap(Self.lightIcon) ?? running?.icon ?? NSWorkspace.shared.icon(for: .application)
        let name = outer.map { FileManager.default.displayName(atPath: $0.bundlePath) } ?? running?.localizedName ?? ""
        let entry = (name, icon)
        apps[pid] = entry
        return entry
    }

    /// The app bundle that holds this bundle in its Contents folder, if any.
    private static func enclosingApp(_ bundle: URL) -> Bundle? {
        var dir = bundle.deletingLastPathComponent()
        while dir.pathComponents.count > 1 {
            if dir.lastPathComponent == "Contents" { return Bundle(url: dir.deletingLastPathComponent()) }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// The app's Default (light) icon even when the system icon style is Dark/Tinted/Clear.
    // ponytail: private IconServices API (ISBundleIcon + ISImageDescriptor, appearance 0 = light);
    // if a macOS update breaks it this returns nil and the system-styled icon shows instead
    private static func lightIcon(_ bundle: URL) -> NSImage? {
        typealias InitURL = @convention(c) (AnyObject, Selector, NSURL) -> AnyObject?
        typealias InitSize = @convention(c) (AnyObject, Selector, CGSize, CGFloat) -> AnyObject?
        typealias SetInt = @convention(c) (AnyObject, Selector, Int) -> Void
        typealias Prepare = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        typealias GetCG = @convention(c) (AnyObject, Selector) -> Unmanaged<CGImage>?
        func imp<T>(_ obj: AnyObject, _ sel: Selector, _: T.Type) -> T? {
            guard obj.responds(to: sel), let m = class_getMethodImplementation(object_getClass(obj), sel) else { return nil }
            return unsafeBitCast(m, to: T.self)
        }
        let initURL = NSSelectorFromString("initWithBundleURL:"), initSize = NSSelectorFromString("initWithSize:scale:")
        let setAppearance = NSSelectorFromString("setAppearance:"), setVariant = NSSelectorFromString("setAppearanceVariant:")
        let prepare = NSSelectorFromString("prepareImageForDescriptor:"), cgImage = NSSelectorFromString("CGImage")
        guard let iconClass = NSClassFromString("ISBundleIcon") as? NSObject.Type,
              let descClass = NSClassFromString("ISImageDescriptor") as? NSObject.Type,
              case let rawIcon = iconClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue(), let icon = imp(rawIcon, initURL, InitURL.self)?(rawIcon, initURL, bundle as NSURL),
              case let rawDesc = descClass.perform(NSSelectorFromString("alloc")).takeUnretainedValue(),
              let desc = imp(rawDesc, initSize, InitSize.self)?(rawDesc, initSize, CGSize(width: 84, height: 84), 2),
              let setA = imp(desc, setAppearance, SetInt.self), let setV = imp(desc, setVariant, SetInt.self)
        else { return nil }
        setA(desc, setAppearance, 0)
        setV(desc, setVariant, 0)
        guard let image = imp(icon, prepare, Prepare.self)?(icon, prepare, desc)?.takeUnretainedValue(),
              let cg = imp(image, cgImage, GetCG.self)?(image, cgImage)?.takeUnretainedValue()
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 84, height: 84))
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
                // app items only: the Handoff item carries the device model as its status label
                if string(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                   let title = string(item, kAXTitleAttribute), let label = string(item, "AXStatusLabel"), !label.isEmpty {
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
