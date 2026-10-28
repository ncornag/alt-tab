import AppKit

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
