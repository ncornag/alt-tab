import CoreGraphics

public enum KeyAction: Equatable {
    case tab, shiftTab, escape, cmdReleased, swallow, passThrough
}

private let tabKey: Int64 = 48
private let escKey: Int64 = 53
private let leftKey: Int64 = 123
private let rightKey: Int64 = 124

public func classify(type: CGEventType, keyCode: Int64, flags: CGEventFlags, active: Bool) -> KeyAction {
    let cmdOnly = flags.contains(.maskCommand) && flags.isDisjoint(with: [.maskControl, .maskAlternate])
    switch type {
    case .keyDown where keyCode == tabKey && cmdOnly:
        return flags.contains(.maskShift) ? .shiftTab : .tab
    case .keyUp where keyCode == tabKey && cmdOnly:
        return .swallow
    case .keyDown where keyCode == escKey && active:
        return .escape
    case .keyDown where active && keyCode == leftKey:
        return .shiftTab
    case .keyDown where active && keyCode == rightKey:
        return .tab
    case .flagsChanged where active && !flags.contains(.maskCommand):
        return .cmdReleased
    case .keyDown where active, .keyUp where active:
        return .swallow  // e.g. Cmd-Q / Cmd-W must not hit the app being left
    default:
        return .passThrough
    }
}
