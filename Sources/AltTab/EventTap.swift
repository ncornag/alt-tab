import CoreGraphics
import Foundation

/// HID-level keyboard tap: it sees Cmd-Tab before session-level taps (other switchers) and before the
/// system switcher acts on it. Runs on its own thread so a busy main thread never delays typing.
/// The handler is called on that thread and returns true to swallow the event.
final class EventTap {
    private var tap: CFMachPort?
    private let handler: (CGEventType, CGEvent) -> Bool
    /// Called on the tap thread after macOS disabled the tap and it was re-enabled; events in between were missed.
    var onReenabled: () -> Void = {}

    init?(handler: @escaping (CGEventType, CGEvent) -> Bool) {
        self.handler = handler
        let mask: CGEventMask = [CGEventType.keyDown, .keyUp, .flagsChanged]
            .reduce(0) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                Unmanaged<EventTap>.fromOpaque(refcon!).takeUnretainedValue().handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return nil }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "event-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            onReenabled()
            return Unmanaged.passUnretained(event)
        }
        return handler(type, event) ? nil : Unmanaged.passUnretained(event)
    }
}
