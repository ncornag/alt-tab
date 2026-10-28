public struct WindowItem: Equatable, Hashable {
    public let windowID: UInt32
    public let pid: Int32
    public init(windowID: UInt32, pid: Int32) {
        self.windowID = windowID
        self.pid = pid
    }
}

public enum SwitcherEvent: Equatable {
    // windows/skipFirst are used only to open a session; skipFirst = the first window is the current one
    case tab(windows: [WindowItem], skipFirst: Bool = true), shiftTab(windows: [WindowItem])
    case escape, cmdReleased
    case delayElapsed(cmdHeld: Bool)
    case hover(Int), click(Int)
    case windowsChanged([WindowItem])
}

public enum Effect: Equatable {
    case startDelay, show, redraw, hide, focus(WindowItem)
}

/// Pure Cmd-Tab session logic; the app feeds it events and executes the returned effects.
public struct Switcher {
    public private(set) var items: [WindowItem] = []
    public private(set) var selected = 0
    public private(set) var isActive = false
    public private(set) var isVisible = false

    public init() {}

    public mutating func handle(_ e: SwitcherEvent) -> [Effect] {
        switch e {
        case .tab(let windows, let skipFirst): return step(+1, opening: windows, skipFirst: skipFirst)
        case .shiftTab(let windows): return step(-1, opening: windows, skipFirst: true)
        case .escape:
            guard isActive else { return [] }
            return reset()
        case .cmdReleased:
            return isActive ? commit() : []
        case .delayElapsed(let cmdHeld):
            guard isActive, !isVisible else { return [] }
            guard cmdHeld else { return commit() }  // release was missed (tap disabled)
            isVisible = true
            return [.show]
        case .hover(let i):
            guard isVisible, items.indices.contains(i), i != selected else { return [] }
            selected = i
            return [.redraw]
        case .click(let i):
            guard isActive, items.indices.contains(i) else { return [] }
            selected = i
            return commit()
        case .windowsChanged(let windows):
            guard isActive else { return [] }
            guard !windows.isEmpty else { return reset() }
            guard windows != items else { return [] }
            let current = items[selected]
            items = windows
            selected = windows.firstIndex(of: current) ?? min(selected, windows.count - 1)
            return isVisible ? [.redraw] : []
        }
    }

    private mutating func step(_ delta: Int, opening windows: [WindowItem], skipFirst: Bool) -> [Effect] {
        guard isActive else {
            guard !windows.isEmpty else { return [] }
            items = windows
            selected = delta > 0 ? (skipFirst && windows.count > 1 ? 1 : 0) : windows.count - 1
            isActive = true
            isVisible = false
            return [.startDelay]
        }
        selected = (selected + delta + items.count) % items.count
        if isVisible { return [.redraw] }
        isVisible = true
        return [.show]
    }

    private mutating func commit() -> [Effect] {
        let target = items[selected]
        return reset() + [.focus(target)]
    }

    /// Ends the session; returns `.hide` if the strip was on screen.
    private mutating func reset() -> [Effect] {
        let wasVisible = isVisible
        items = []
        selected = 0
        isActive = false
        isVisible = false
        return wasVisible ? [.hide] : []
    }
}
