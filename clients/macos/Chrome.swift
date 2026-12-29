import Foundation

func openChrome(_ tool: ToolLink?) -> String {
    guard let tool else { return "That tool isn't configured." }
    let state = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/Google/Chrome/Local State")
    guard let data = try? Data(contentsOf: state),
          let args = tool.arguments(localState: data) else {
        return "Check your Chrome profile and tool address."
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath:
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    process.arguments = args
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
        try process.run()
        // A running Chrome instance forwards the request and exits. A cold start stays alive.
        for _ in 0..<10 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if !process.isRunning && process.terminationStatus != 0 {
            return "Chrome rejected the request."
        }
        return "Opening it in Chrome."
    } catch {
        return "I couldn't launch Chrome."
    }
}
