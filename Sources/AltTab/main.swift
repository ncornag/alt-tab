import AppKit
import os
import ServiceManagement
import SwitcherCore

if CommandLine.arguments.contains("--list") {
    let windows = Windows()
    _ = windows.current()  // warm-up: first call pays framework setup
    let start = Date()
    let refs = windows.current()
    let ms = Date().timeIntervalSince(start) * 1000
    var finished = false
    windows.refreshTitles(for: Set(refs.map(\.pid))) { finished = true }
    let deadline = Date().addingTimeInterval(1)
    while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    for r in refs {
        let app = NSRunningApplication(processIdentifier: r.pid)?.localizedName ?? "?"
        print("\(r.windowID)\t\(r.pid)\t\(app)\t\(windows.title(for: r, among: refs))")
    }
    print(String(format: "current() took %.1f ms", ms))
    exit(0)
}

/// Delay before the strip appears, so quick taps switch without flashing it.
private let showDelay = 0.1

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let windows = Windows()
    private let panel = StripPanel()
    private var switcher = Switcher()
    private var tap: EventTap?
    private var delay: DispatchWorkItem?
    /// Last window we focused; the window order can lag behind it for a moment.
    private var lastFocus: (window: WindowItem, at: Date)?
    /// Whether a Cmd-Tab session is open, as seen by the tap thread, which must decide synchronously
    /// what to swallow. The tap thread sets it on key events; main clears it when it ends a session itself.
    private let tapActive = OSAllocatedUnfairLock(initialState: false)
    /// Tap thread only: the Esc that cancelled a session also has its key-up swallowed.
    private var swallowEscUp = false
    private var statusItem: NSStatusItem?
    private let grantItem = NSMenuItem(title: "Grant Accessibility…", action: #selector(openAccessibility), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at login", action: #selector(toggleLogin), keyEquivalent: "")
    private var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.onHover = { [unowned self] in run(.hover($0)) }
        panel.onClick = { [unowned self] in run(.click($0)) }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [unowned self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                windows.forget(pid: app.processIdentifier)
            }
            run(.windowsChanged(windows.current()))
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [unowned self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            windows.refreshTitles(for: [app.processIdentifier]) {}
        }

        // Warm up enumeration, titles and the panel's first draw (~150 ms cold) so the first Cmd-Tab is fast.
        let current = windows.current()
        windows.refreshTitles(for: Set(current.map(\.pid))) {}
        windows.refreshBadges {}
        panel.warmUp(current.map { Tile(icon: windows.icon(for: $0.pid), title: windows.title(for: $0, among: current), badge: windows.badge(for: $0.pid)) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [unowned self] in
            if !switcher.isVisible { panel.dismiss() }  // a real Cmd-Tab may have shown it meanwhile
        }
        setUpStatusItem()
        startTap(prompt: true)
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "AltTab")
        item.button?.image?.isTemplate = true
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        grantItem.target = self
        loginItem.target = self
        menu.items = [grantItem, loginItem, .separator(),
                      NSMenuItem(title: "Quit AltTab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")]
        item.menu = menu
        statusItem = item

        if isBundled && !UserDefaults.standard.bool(forKey: "didSetLoginDefault") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: "didSetLoginDefault")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        grantItem.isHidden = AXIsProcessTrusted()
        loginItem.isEnabled = isBundled
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLogin() {
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
        } else {
            try? SMAppService.mainApp.register()
        }
    }

    private func startTap(prompt: Bool) {
        if prompt {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        if let tap = EventTap(handler: { [unowned self] in handleKey($0, $1) }) {
            tap.onReenabled = { [unowned self] in
                guard !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) else { return }
                tapActive.withLock { $0 = false }
                DispatchQueue.main.async { [unowned self] in run(.cmdReleased) }  // release missed while disabled
            }
            self.tap = tap
        } else {
            if prompt { print("AltTab: waiting for Accessibility permission…") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startTap(prompt: false) }
        }
    }

    /// Runs on the tap thread: decide synchronously whether to swallow, then hand the work to main.
    private func handleKey(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp && keyCode == 53 && swallowEscUp {
            swallowEscUp = false
            return true
        }
        let action = classify(type: type, keyCode: keyCode, flags: event.flags, active: tapActive.withLock { $0 })
        switch action {
        case .tab, .shiftTab:
            tapActive.withLock { $0 = true }
            DispatchQueue.main.async { [unowned self] in tabPressed(forward: action == .tab) }
            return true
        case .escape:
            tapActive.withLock { $0 = false }
            swallowEscUp = true
            DispatchQueue.main.async { [unowned self] in run(.escape) }
            return true
        case .swallow:
            return true
        case .cmdReleased:
            tapActive.withLock { $0 = false }
            DispatchQueue.main.async { [unowned self] in run(.cmdReleased) }
            return false
        case .passThrough:
            return false
        }
    }

    private func tabPressed(forward: Bool) {
        if switcher.isActive {
            run(.windowsChanged(windows.current()))
            run(forward ? .tab(windows: []) : .shiftTab(windows: []))
            return
        }
        var list = windows.current()
        // If the frontmost app has no window (last one closed, desktop clicked), the first window is the previous one.
        var skipFirst = list.first?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
        // ponytail: the window order can lag a switch made <0.5 s ago; trust our own last focus instead
        if let last = lastFocus, Date().timeIntervalSince(last.at) < 0.5, let i = list.firstIndex(of: last.window) {
            list.insert(list.remove(at: i), at: 0)
            skipFirst = true
        }
        run(forward ? .tab(windows: list, skipFirst: skipFirst) : .shiftTab(windows: list))
        guard switcher.isActive else {
            tapActive.withLock { $0 = false }  // no windows: nothing to switch to
            return
        }
        windows.refreshTitles(for: Set(switcher.items.map(\.pid))) { [unowned self] in
            if switcher.isVisible { render() }
        }
        windows.refreshBadges { [unowned self] in
            if switcher.isVisible { render() }
        }
    }

    private func run(_ event: SwitcherEvent) {
        let start = Date()
        let effects = switcher.handle(event)
        if !switcher.isActive {
            switch event {
            case .click, .delayElapsed, .windowsChanged: tapActive.withLock { $0 = false }  // ended on main
            default: break
            }
        }
        for effect in effects {
            switch effect {
            case .startDelay:
                delay?.cancel()
                let item = DispatchWorkItem { [unowned self] in
                    let held = CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand)
                    run(.delayElapsed(cmdHeld: held))
                }
                delay = item
                DispatchQueue.main.asyncAfter(deadline: .now() + showDelay, execute: item)
            case .show:
                render()
                panel.present()
                #if DEBUG
                FileHandle.standardError.write(String(format: "strip shown in %.1f ms\n", Date().timeIntervalSince(start) * 1000).data(using: .utf8)!)
                #endif
            case .redraw:
                render()
            case .hide:
                panel.dismiss()
            case .focus(let window):
                lastFocus = (window, Date())
                windows.focus(window)
            }
        }
    }

    private func render() {
        panel.render(switcher.items.map { Tile(icon: windows.icon(for: $0.pid), title: windows.title(for: $0, among: switcher.items), badge: windows.badge(for: $0.pid)) },
                     selected: switcher.selected)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
