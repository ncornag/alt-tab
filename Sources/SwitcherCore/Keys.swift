import CoreGraphics

public enum KeyAction: Equatable {
    case tab, shiftTab, escape, cmdReleased, swallow, passThrough
}

private let tabKey: Int64 = 48
private let escKey: Int64 = 53

public func classify(type: CGEventType, keyCode: Int64, flags: CGEventFlags, active: Bool) -> KeyAction {
    let cmdOnly = flags.contains(.maskCommand) && flags.isDisjoint(with: [.maskControl, .maskAlternate])
    switch type {
    case .keyDown where keyCode == tabKey && cmdOnly:
        return flags.contains(.maskShift) ? .shiftTab : .tab
    case .keyUp where keyCode == tabKey && cmdOnly:
        return .swallow
    case .keyDown where keyCode == escKey && active:
        return .escape
    case .flagsChanged where active && !flags.contains(.maskCommand):
        return .cmdReleased
    default:
        return .passThrough
    }
}
