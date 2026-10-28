import AppKit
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
        print("\(r.windowID)\t\(r.pid)\t\(app)\t\(windows.title(for: r))")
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
    private var statusItem: NSStatusItem?
    private let grantItem = NSMenuItem(title: "Grant Accessibility…", action: #selector(openAccessibility), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at login", action: #selector(toggleLogin), keyEquivalent: "")
    private var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.onHover = { [unowned self] in run(.hover($0)) }
        panel.onClick = { [unowned self] in run(.click($0)) }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [unowned self] _ in
            run(.windowsChanged(windows.current()))
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [unowned self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            windows.refreshTitles(for: [app.processIdentifier]) {}
        }

        // Warm up enumeration, titles and the panel's first draw (~150 ms cold) so the first Cmd-Tab is fast.
        let current = windows.current()
        windows.refreshTitles(for: Set(current.map(\.pid))) {}
        panel.render(current.map { Tile(icon: windows.icon(for: $0.pid), title: windows.title(for: $0)) }, selected: 0)
        panel.alphaValue = 0
        panel.present()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [unowned self] in
            panel.dismiss()
            panel.alphaValue = 1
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
                if switcher.isActive && !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) {
                    run(.cmdReleased)  // the release happened while the tap was disabled
                }
            }
            self.tap = tap
        } else {
            if prompt { print("AltTab: waiting for Accessibility permission…") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.startTap(prompt: false) }
        }
    }

    private func handleKey(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let action = classify(type: type, keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                              flags: event.flags, active: switcher.isActive)
        switch action {
        case .tab, .shiftTab:
            let wasActive = switcher.isActive
            if wasActive { run(.windowsChanged(windows.current())) }
            let list = wasActive ? [] : windows.current()
            // If the frontmost app has no window (last one closed, desktop clicked), the first window is the previous one.
            let skipFirst = list.first?.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
            run(action == .tab ? .tab(windows: list, skipFirst: skipFirst) : .shiftTab(windows: list))
            if !wasActive && switcher.isActive {
                windows.refreshTitles(for: Set(switcher.items.map(\.pid))) { [unowned self] in
                    if switcher.isVisible { render() }
                }
            }
            return true
        case .escape:
            run(.escape)
            return true
        case .swallow:
            return true
        case .cmdReleased:
            run(.cmdReleased)
            return false
        case .passThrough:
            return false
        }
    }

    private func run(_ event: SwitcherEvent) {
        let start = Date()
        for effect in switcher.handle(event) {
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
                print(String(format: "strip shown in %.1f ms", Date().timeIntervalSince(start) * 1000))
                #endif
            case .redraw:
                render()
            case .hide:
                panel.dismiss()
            case .focus(let window):
                windows.focus(window)
            }
        }
    }

    private func render() {
        panel.render(switcher.items.map { Tile(icon: windows.icon(for: $0.pid), title: windows.title(for: $0)) },
                     selected: switcher.selected)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
