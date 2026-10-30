import AppKit

private func bootWrite(_ message: String) {
    let line = "\(message)\n"
    fputs(line, stderr)
    fflush(stderr)
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MeoCursor-boot.log")
    if let data = line.data(using: .utf8) {
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }
}

bootWrite("MeoCursor boot \(Date())")

// Prevent AppKit "unexpectedly quit while reopening windows" modal from blocking the UI.
// That dialog owns an _NSAlertPanel and makes the portal list / toolbar button look dead.
do {
    let defaults = UserDefaults.standard
    defaults.set(false, forKey: "NSQuitAlwaysKeepsWindows")
    defaults.set(true, forKey: "ApplePersistenceIgnoreState")
    let savedState = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Saved Application State/com.meetrice.meocursor.savedState")
    try? FileManager.default.removeItem(at: savedState)
} 

// Keep a strong global so NSApplication's weak delegate cannot be released early.
private let appDelegate = AppDelegate()

let app = NSApplication.shared
app.delegate = appDelegate
app.setActivationPolicy(.regular)
bootWrite("entering app.run()")
app.run()
bootWrite("app.run() returned")
