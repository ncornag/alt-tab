import CoreGraphics
import Foundation

/// Filters `CGWindowListCopyWindowInfo` output (front-to-back) down to switchable windows, keeping order.
public func switchableWindows(_ info: [[String: Any]], regularPIDs: Set<Int32>, ownPID: Int32) -> [WindowItem] {
    info.compactMap { w in
        func num(_ key: CFString) -> NSNumber? { w[key as String] as? NSNumber }
        guard let id = num(kCGWindowNumber)?.uint32Value,
              let pid = num(kCGWindowOwnerPID)?.int32Value,
              num(kCGWindowLayer)?.intValue == 0,
              (num(kCGWindowAlpha)?.doubleValue ?? 0) > 0,
              regularPIDs.contains(pid), pid != ownPID,
              let bounds = w[kCGWindowBounds as String] as? [String: Any],
              // ponytail: size heuristic drops toolbars/popovers; switch to AX subrole check if real windows go missing
              ((bounds["Width"] as? NSNumber)?.doubleValue ?? 0) >= 50,
              ((bounds["Height"] as? NSNumber)?.doubleValue ?? 0) >= 50
        else { return nil }
        return WindowItem(windowID: id, pid: pid)
    }
}

public func displayTitle(_ axTitle: String?, appName: String) -> String {
    guard let t = axTitle, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return appName }
    return t
}
